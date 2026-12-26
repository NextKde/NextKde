import QtQuick
import QtQuick.Controls
import "BuddyTimerEngine.mjs" as TimerEngine
import "BuddyPhrases.mjs" as Phrases
import "BuddyChatter.mjs" as Chatter
import "BuddyEvents.mjs" as Events

// Dedicated focusable settings UI for Dock Buddy, hosted inside DockWidgetSettingsWindow.
// Provides 4 tabs:
//   1. Eye-Care & Long-Break Rhythm
//   2. Built-in & Custom Phrase Library (with live JSON file sync)
//   3. 4-Widget Linked Broadcasts (Clock/PIM, Music, Weather, System)
//   4. Companion Skins, Interactions & Quiet Hours
Item {
    id: root

    property var settings: ({})
    property var appearance: null

    readonly property real textScale: appearance?.textScale ?? 1
    // Compact labels share a fixed-size cell with artwork or controls.
    readonly property real compactScale: Math.min(1.2, textScale)
    property var host: null
    signal apply(var next)

    readonly property bool isZh: String(appearance && appearance.locale ? appearance.locale : "").toLowerCase().startsWith("zh")
    readonly property string langCode: isZh ? "zh-CN" : "en"
    readonly property bool isDark: Boolean(appearance && appearance.isDark)
    readonly property bool material: appearance ? appearance.style === "material" : false
    readonly property var pal: material && appearance && appearance.palette ? appearance.palette : ({})
    readonly property color ink: material
        ? (pal.onSurface ?? (appearance ? appearance.foreground : "#1e293b"))
        : (appearance && appearance.foreground ? appearance.foreground : (isDark ? "#fbfcff" : "#0e1015"))
    readonly property color subInk: Qt.rgba(ink.r, ink.g, ink.b, 0.68)
    readonly property color accent: material ? (pal.primary ?? "#2563eb") : "#0a84ff"
    readonly property color cardBg: Qt.rgba(ink.r, ink.g, ink.b, isDark ? 0.08 : 0.05)
    readonly property color borderCol: Qt.rgba(ink.r, ink.g, ink.b, 0.14)

    property int activeTab: 0 // 0=timer, 1=phrases, 2=linked, 3=buddy
    property int phraseSubTab: 0 // 0=chatter & easter eggs, 1=eyecare & health
    property string newPhraseCat: "eyecare"
    property string newChatterSkin: "all"
    property string jsonErrorText: ""
    property string chatterJsonErrorText: ""
    property var phraseDoc: Phrases.cloneDefaultPhraseDoc()
    property var chatterDoc: Chatter.cloneDefaultChatterDoc()

    readonly property var timerConfig: TimerEngine.normalizeTimerConfig(settings?.timerConfig)
    readonly property var linkConfig: Events.normalizeLinkConfig(settings?.linkConfig)
    readonly property string skin: String(settings?.skin ?? "cat")
    readonly property bool personalityEnabled: settings?.personalityEnabled !== false
    readonly property string doubleClickAction: {
        const raw = String(settings?.doubleClickAction ?? "")
        if (raw === "toggleTimer" || raw === "healthTip") return raw
        return "chatter"
    }
    readonly property bool muted: settings?.muted === true
    readonly property bool soundEnabled: settings?.soundEnabled !== false
    readonly property bool systemNotifyFallback: settings?.systemNotifyFallback !== false

    readonly property int dataFileRev: (host && host.dataFileRevision !== undefined) ? Number(host.dataFileRevision) : 0
    readonly property string phraseFilePath: (host && typeof host.dataFilePath === "function")
        ? host.dataFilePath("phrases.json") : "~/.config/kos/widgets/org.nextkde.dock.eyes/phrases.json"
    readonly property string chatterFilePath: (host && typeof host.dataFilePath === "function")
        ? host.dataFilePath("pet-chatter.json") : "~/.config/kos/widgets/org.nextkde.dock.eyes/pet-chatter.json"

    function reloadPhraseDoc() {
        if (!host || typeof host.readDataFile !== "function") return
        const raw = host.readDataFile("phrases.json")
        const parsed = Phrases.parsePhraseDocument(raw)
        if (parsed.ok && parsed.doc) {
            root.phraseDoc = parsed.doc
            root.jsonErrorText = ""
        } else {
            root.jsonErrorText = parsed.error || "Invalid JSON"
        }
    }

    function reloadChatterDoc() {
        if (!host || typeof host.readDataFile !== "function") return
        const raw = host.readDataFile("pet-chatter.json")
        const parsed = Chatter.parseChatterDocument(raw)
        if (parsed.ok && parsed.doc) {
            root.chatterDoc = parsed.doc
            root.chatterJsonErrorText = ""
        } else {
            root.chatterJsonErrorText = parsed.error || "Invalid JSON"
        }
    }

    function reloadAllDocs() {
        reloadPhraseDoc()
        reloadChatterDoc()
    }

    function savePhraseDoc(nextDoc) {
        root.phraseDoc = Phrases.normalizePhraseDoc(nextDoc)
        root.jsonErrorText = ""
        if (host && typeof host.writeDataFile === "function")
            host.writeDataFile("phrases.json", Phrases.serializePhraseDocument(root.phraseDoc))
    }

    function saveChatterDoc(nextDoc) {
        root.chatterDoc = Chatter.normalizeChatterDoc(nextDoc)
        root.chatterJsonErrorText = ""
        if (host && typeof host.writeDataFile === "function")
            host.writeDataFile("pet-chatter.json", Chatter.serializeChatterDocument(root.chatterDoc))
    }

    onDataFileRevChanged: reloadAllDocs()
    onHostChanged: reloadAllDocs()
    Component.onCompleted: reloadAllDocs()

    function patchTop(partial) {
        root.apply(Object.assign({}, root.settings || ({}), partial))
    }

    function patchTimerCfg(partial) {
        const next = Object.assign({}, root.timerConfig, partial)
        patchTop({ timerConfig: TimerEngine.normalizeTimerConfig(next) })
    }

    function patchLinkSection(section, partial) {
        const next = Events.normalizeLinkConfig(root.linkConfig)
        next[section] = Object.assign({}, next[section], partial)
        patchTop({ linkConfig: Events.normalizeLinkConfig(next) })
    }

    implicitHeight: mainCol.implicitHeight + 8

    // Reusable inline helper components
    component SectionCard: Rectangle {
        default property alias inner: innerCol.data
        width: mainCol.width
        height: innerCol.implicitHeight + 24
        radius: 14
        color: root.cardBg
        border.width: 1
        border.color: root.borderCol
        Column {
            id: innerCol
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
            spacing: 10
        }
    }

    component ToggleRow: Item {
        property string label: ""
        property string hint: ""
        property bool checked: false
        signal toggled(bool value)
        width: parent ? parent.width : 300
        height: Math.max(28, textCol.implicitHeight)

        Column {
            id: textCol
            anchors { left: parent.left; right: sw.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 1
            Text {
                width: parent.width
                text: label
                color: root.ink
                wrapMode: Text.WordWrap
                font { pixelSize: Math.round(12 * root.textScale); weight: Font.Medium }
            }
            Text {
                visible: hint.length > 0
                width: parent.width
                text: hint
                color: root.subInk
                wrapMode: Text.WordWrap
                font.pixelSize: Math.round(10 * root.textScale)
            }
        }
        Switch {
            id: sw
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            checked: parent.checked
            onToggled: parent.toggled(checked)
        }
    }

    component StepperRow: Item {
        id: stepperRow
        property string label: ""
        property string unit: ""
        property int value: 0
        property int minVal: 0
        property int maxVal: 100
        property int step: 1
        property string zeroText: ""
        property bool _suppressBlurCommit: false
        signal valueEdited(int nextVal)
        width: parent ? parent.width : 300
        height: 28

        function parsedOrCurrent() {
            const raw = valInput.text.trim()
            if (raw.length === 0 || raw === "-") return stepperRow.value
            const n = parseInt(raw, 10)
            if (!Number.isFinite(n)) return stepperRow.value
            return Math.max(stepperRow.minVal, Math.min(stepperRow.maxVal, n))
        }

        function commitInput() {
            const nextVal = parsedOrCurrent()
            valInput.text = String(nextVal)
            if (nextVal !== stepperRow.value)
                stepperRow.valueEdited(nextVal)
        }

        function cancelInput() {
            stepperRow._suppressBlurCommit = true
            valInput.text = String(stepperRow.value)
            valInput.focus = false
            stepperRow._suppressBlurCommit = false
        }

        function stepBy(delta) {
            const base = valInput.activeFocus ? parsedOrCurrent() : stepperRow.value
            const nextVal = Math.max(stepperRow.minVal, Math.min(stepperRow.maxVal, base + delta))
            if (valInput.activeFocus) {
                stepperRow._suppressBlurCommit = true
                valInput.focus = false
                stepperRow._suppressBlurCommit = false
            }
            valInput.text = String(nextVal)
            if (nextVal !== stepperRow.value)
                stepperRow.valueEdited(nextVal)
        }

        onValueChanged: {
            if (!valInput.activeFocus)
                valInput.text = String(stepperRow.value)
        }

        Text {
            anchors { left: parent.left; right: stepperBox.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            text: stepperRow.label
            color: root.ink
            elide: Text.ElideRight
            font { pixelSize: Math.round(12 * root.compactScale); weight: Font.Medium }
        }

        Row {
            id: stepperBox
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 4

            Rectangle {
                width: 24; height: 24; radius: 12
                color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b,
                    (stepperRow.value > stepperRow.minVal || valInput.activeFocus) ? 0.14 : 0.05)
                Text {
                    anchors.centerIn: parent
                    text: "−"
                    color: (stepperRow.value > stepperRow.minVal || valInput.activeFocus) ? root.ink : root.subInk
                    font { pixelSize: 13; weight: Font.Bold }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: stepperRow.value > stepperRow.minVal || valInput.activeFocus
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: stepperRow.stepBy(-stepperRow.step)
                }
            }

            Rectangle {
                id: valuePill
                width: Math.max(66, valLbl.implicitWidth + 16, editRow.implicitWidth + 16)
                height: 24
                radius: 8
                color: valInput.activeFocus
                    ? Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.13)
                    : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, pillHover.containsMouse ? 0.12 : 0.08)
                border.width: (valInput.activeFocus || pillHover.containsMouse) ? 1 : 0
                border.color: valInput.activeFocus ? root.accent : root.borderCol

                Text {
                    id: valLbl
                    visible: !valInput.activeFocus
                    anchors.centerIn: parent
                    text: (stepperRow.value === 0 && stepperRow.zeroText.length > 0)
                        ? stepperRow.zeroText
                        : (stepperRow.value + (stepperRow.unit.length > 0 ? (" " + stepperRow.unit) : ""))
                    color: root.ink
                    font { pixelSize: Math.round(11 * root.compactScale); weight: Font.DemiBold }
                }

                Row {
                    id: editRow
                    visible: valInput.activeFocus
                    anchors.centerIn: parent
                    spacing: 3

                    TextInput {
                        id: valInput
                        objectName: "stepperInput"
                        text: String(stepperRow.value)
                        width: Math.max(24, Math.min(48, contentWidth + 6))
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: TextInput.AlignHCenter
                        verticalAlignment: TextInput.AlignVCenter
                        color: root.ink
                        selectionColor: Qt.alpha(root.accent, 0.35)
                        selectedTextColor: root.ink
                        selectByMouse: true
                        activeFocusOnTab: true
                        inputMethodHints: stepperRow.minVal < 0 ? Qt.ImhFormattedNumbersOnly : Qt.ImhDigitsOnly
                        font { pixelSize: Math.round(11 * root.compactScale); weight: Font.DemiBold }
                        validator: RegularExpressionValidator {
                            regularExpression: stepperRow.minVal < 0 ? /^-?\d{0,4}$/ : /^\d{0,4}$/
                        }
                        onActiveFocusChanged: {
                            if (activeFocus) {
                                text = String(stepperRow.value)
                                selectAll()
                            } else if (!stepperRow._suppressBlurCommit) {
                                stepperRow.commitInput()
                            }
                        }
                        onAccepted: {
                            stepperRow._suppressBlurCommit = true
                            stepperRow.commitInput()
                            valInput.focus = false
                            stepperRow._suppressBlurCommit = false
                        }
                        Keys.onEscapePressed: event => {
                            stepperRow.cancelInput()
                            if (event) event.accepted = true
                        }
                        Keys.onUpPressed: event => {
                            const n = Math.min(stepperRow.maxVal, stepperRow.parsedOrCurrent() + stepperRow.step)
                            valInput.text = String(n)
                            valInput.selectAll()
                            if (n !== stepperRow.value)
                                stepperRow.valueEdited(n)
                            if (event) event.accepted = true
                        }
                        Keys.onDownPressed: event => {
                            const n = Math.max(stepperRow.minVal, stepperRow.parsedOrCurrent() - stepperRow.step)
                            valInput.text = String(n)
                            valInput.selectAll()
                            if (n !== stepperRow.value)
                                stepperRow.valueEdited(n)
                            if (event) event.accepted = true
                        }
                    }

                    Text {
                        visible: stepperRow.unit.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: stepperRow.unit
                        color: root.subInk
                        font { pixelSize: Math.round(10 * root.compactScale); weight: Font.Medium }
                    }
                }

                MouseArea {
                    id: pillHover
                    anchors.fill: parent
                    visible: !valInput.activeFocus
                    hoverEnabled: true
                    cursorShape: Qt.IBeamCursor
                    onClicked: {
                        valInput.forceActiveFocus()
                        valInput.selectAll()
                    }
                }
            }

            Rectangle {
                width: 24; height: 24; radius: 12
                color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b,
                    (stepperRow.value < stepperRow.maxVal || valInput.activeFocus) ? 0.14 : 0.05)
                Text {
                    anchors.centerIn: parent
                    text: "+"
                    color: (stepperRow.value < stepperRow.maxVal || valInput.activeFocus) ? root.ink : root.subInk
                    font { pixelSize: 13; weight: Font.Bold }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: stepperRow.value < stepperRow.maxVal || valInput.activeFocus
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: stepperRow.stepBy(stepperRow.step)
                }
            }
        }
    }

    Column {
        id: mainCol
        width: parent.width
        spacing: 12

        // ── Tab Bar ───────────────────────────────────────────────────────
        Row {
            width: parent.width
            spacing: 6

            Repeater {
                model: [
                    { idx: 0, zh: "护眼节律", en: "Timer" },
                    { idx: 1, zh: "播报词库", en: "Phrases" },
                    { idx: 2, zh: "组件联动", en: "Linked" },
                    { idx: 3, zh: "角色互动", en: "Buddy" }
                ]
                delegate: Rectangle {
                    required property var modelData
                    readonly property bool sel: root.activeTab === modelData.idx
                    width: (parent.width - 18) / 4
                    height: 30
                    radius: 15
                    color: sel ? root.accent : root.cardBg
                    border.width: 1
                    border.color: sel ? root.accent : root.borderCol
                    Text {
                        anchors.centerIn: parent
                        text: root.isZh ? modelData.zh : modelData.en
                        color: sel ? "#ffffff" : root.ink
                        font { pixelSize: Math.round(12 * root.compactScale); weight: sel ? Font.Bold : Font.Medium }
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.activeTab = modelData.idx
                    }
                }
            }
        }

        // ══════════════════════════════════════════════════════════════════
        // Tab 0: Eye-Care & Long-Break Rhythm
        // ══════════════════════════════════════════════════════════════════
        Column {
            visible: root.activeTab === 0
            width: parent.width
            spacing: 10

            SectionCard {
                Text {
                    text: root.isZh ? "时间间隔与大休息周期" : "Intervals & Long-Break Cycle"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                StepperRow {
                    label: root.isZh ? "专注用眼时长" : "Focus interval"
                    unit: root.isZh ? "分钟" : "min"
                    value: root.timerConfig.focusMinutes
                    minVal: 1; maxVal: 180; step: 5
                    onValueEdited: v => root.patchTimerCfg({ focusMinutes: v })
                }
                StepperRow {
                    label: root.isZh ? "小休息时长（远眺）" : "Short break duration"
                    unit: root.isZh ? "秒" : "sec"
                    value: root.timerConfig.shortBreakSeconds
                    minVal: 10; maxVal: 600; step: 10
                    onValueEdited: v => root.patchTimerCfg({ shortBreakSeconds: v })
                }
                StepperRow {
                    label: root.isZh ? "每几次休息后大休" : "Rounds before long break"
                    unit: root.isZh ? "次" : "rounds"
                    zeroText: root.isZh ? "关闭" : "Off"
                    value: root.timerConfig.longBreakInterval
                    minVal: 0; maxVal: 12; step: 1
                    onValueEdited: v => root.patchTimerCfg({ longBreakInterval: v })
                }
                StepperRow {
                    visible: root.timerConfig.longBreakInterval > 0
                    label: root.isZh ? "大休息时长" : "Long break duration"
                    unit: root.isZh ? "分钟" : "min"
                    value: root.timerConfig.longBreakMinutes
                    minVal: 1; maxVal: 60; step: 1
                    onValueEdited: v => root.patchTimerCfg({ longBreakMinutes: v })
                }
                StepperRow {
                    label: root.isZh ? "延后提醒时长" : "Snooze duration"
                    unit: root.isZh ? "分钟" : "min"
                    value: root.timerConfig.snoozeMinutes
                    minVal: 1; maxVal: 30; step: 1
                    onValueEdited: v => root.patchTimerCfg({ snoozeMinutes: v })
                }
            }

            SectionCard {
                Text {
                    text: root.isZh ? "流转与提醒方式" : "Flow & Notifications"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }

                Column {
                    width: parent.width
                    spacing: 6

                    Row {
                        width: parent.width
                        Text {
                            width: parent.width - previewOverlayBtn.width
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.isZh ? "护眼通知展示位置" : "Eye-care notification style"
                            color: root.ink
                            font { pixelSize: Math.round(12 * root.compactScale); weight: Font.Medium }
                        }
                        Rectangle {
                            id: previewOverlayBtn
                            width: previewOverlayLbl.implicitWidth + 14
                            height: 22
                            radius: 11
                            color: Qt.alpha(root.accent, 0.16)
                            Text {
                                id: previewOverlayLbl
                                anchors.centerIn: parent
                                text: root.isZh ? "预览中央大卡片" : "Preview Center"
                                color: root.accent
                                font { pixelSize: Math.round(10 * root.compactScale); weight: Font.DemiBold }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.patchTop({ previewOverlaySeq: Number(root.settings?.previewOverlaySeq ?? 0) + 1 })
                                    if (root.host && typeof root.host.closeSettings === "function")
                                        root.host.closeSettings()
                                }
                            }
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: 8
                        Repeater {
                            model: [
                                { id: "center", zh: "屏幕中央置顶大卡片", en: "Screen-Center Overlay" },
                                { id: "callout", zh: "Dock 胶囊气泡", en: "Dock Callout Bubble" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool sel: root.timerConfig.breakDisplayMode === modelData.id
                                width: (parent.width - 8) / 2
                                height: 28
                                radius: 14
                                color: sel ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.08)
                                Text {
                                    anchors.centerIn: parent
                                    text: root.isZh ? modelData.zh : modelData.en
                                    color: sel ? "#ffffff" : root.ink
                                    font { pixelSize: Math.round(11 * root.compactScale); weight: sel ? Font.Bold : Font.Medium }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.patchTimerCfg({ breakDisplayMode: modelData.id })
                                }
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        text: root.timerConfig.breakDisplayMode === "center"
                            ? (root.isZh
                                ? "已关闭护眼的 Dock 胶囊气泡与右上角系统通知，到点直接置顶全屏中央大卡片。"
                                : "Shows a top-most centered break card and suppresses Dock callouts and corner banners for eye care.")
                            : (root.isZh
                                ? "在 Dock 胶囊上方弹出轻量气泡；若 Dock 自动隐藏则回退为右上角系统通知。"
                                : "Shows a lightweight bubble above the Dock, falling back to corner notifications when hidden.")
                        color: root.subInk
                        wrapMode: Text.WordWrap
                        font.pixelSize: Math.round(10 * root.compactScale)
                    }
                }

                ToggleRow {
                    label: root.isZh ? "专注到期自动开始休息倒计时" : "Auto-start break when focus ends"
                    hint: root.isZh ? "关闭时到点会弹出提醒等待你确认或延后" : "When off, waits for confirmation or snooze"
                    checked: root.timerConfig.autoStartBreak
                    onToggled: v => root.patchTimerCfg({ autoStartBreak: v })
                }
                ToggleRow {
                    label: root.isZh ? "休息结束后自动开始下一轮专注" : "Auto-start next focus after break"
                    checked: root.timerConfig.autoLoopFocus
                    onToggled: v => root.patchTimerCfg({ autoLoopFocus: v })
                }
                ToggleRow {
                    label: root.isZh ? "锁屏时自动暂停计时" : "Pause countdown when screen locks"
                    checked: root.timerConfig.pauseOnSessionLock
                    onToggled: v => root.patchTimerCfg({ pauseOnSessionLock: v })
                }
                ToggleRow {
                    label: root.isZh ? "提醒时播放提示音" : "Play gentle chime on alerts"
                    hint: {
                        if (!root.soundEnabled || !root.host) return ""
                        if (root.host.systemDoNotDisturb)
                            return root.isZh ? "系统当前处于免打扰模式，自动提示音会暂时静音" : "System Do Not Disturb is on—automatic chimes are muted"
                        return root.isZh
                            ? "休息结束时不再弹窗，直接播放结束提示音（远眺无需看屏）"
                            : "Dismisses the break card and plays a chime when breaks end—no need to watch the screen"
                    }
                    checked: root.soundEnabled
                    onToggled: v => root.patchTop({ soundEnabled: v })
                }
                Row {
                    width: parent.width
                    spacing: 8
                    Item { width: Math.max(0, parent.width - testChimeBtn.width - 8); height: 1 }
                    Rectangle {
                        id: testChimeBtn
                        width: testChimeLbl.implicitWidth + 16
                        height: 22
                        radius: 11
                        color: testChimeMouse.containsMouse ? Qt.alpha(root.accent, 0.24) : Qt.alpha(root.accent, 0.16)
                        Text {
                            id: testChimeLbl
                            anchors.centerIn: parent
                            text: root.isZh ? "试听提示音" : "Test Chime"
                            color: root.accent
                            font { pixelSize: Math.round(10 * root.compactScale); weight: Font.DemiBold }
                        }
                        MouseArea {
                            id: testChimeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.host && typeof root.host.invokeAction === "function" && root.host.hasAction("shell.play-sound"))
                                    root.host.invokeAction("shell.play-sound", { tone: "break-end", ignoreDnd: true })
                            }
                        }
                    }
                }
                ToggleRow {
                    label: root.isZh ? "Dock 隐藏时发送右上角系统通知兜底" : "Fallback to corner notification when Dock is hidden"
                    hint: root.timerConfig.breakDisplayMode === "center"
                        ? (root.isZh ? "仅作用于其他联动告警；中央置顶护眼模式下已关闭右上角通知" : "Applies only to linked alerts; suppressed for center-mode eye care")
                        : ""
                    checked: root.systemNotifyFallback
                    onToggled: v => root.patchTop({ systemNotifyFallback: v })
                }
            }
        }

        // ══════════════════════════════════════════════════════════════════
        // Tab 1: Phrase Libraries (Pet Chatter + Eye-Care Health) & JSON Sync
        // ══════════════════════════════════════════════════════════════════
        Column {
            visible: root.activeTab === 1
            width: parent.width
            spacing: 10

            // Sub-tab Switcher
            Row {
                width: parent.width
                spacing: 8

                Repeater {
                    model: [
                        { idx: 0, zh: "宠物趣味词库 & 彩蛋", en: "Pet Chatter & Eggs" },
                        { idx: 1, zh: "护眼健康词库", en: "Eye-Care & Health" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool sel: root.phraseSubTab === modelData.idx
                        width: (parent.width - 8) / 2
                        height: 30
                        radius: 15
                        color: sel ? Qt.alpha(root.accent, 0.22) : root.cardBg
                        border.width: 1
                        border.color: sel ? root.accent : root.borderCol
                        Text {
                            anchors.centerIn: parent
                            text: root.isZh ? modelData.zh : modelData.en
                            color: sel ? root.accent : root.ink
                            font { pixelSize: Math.round(11 * root.compactScale); weight: sel ? Font.Bold : Font.Medium }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.phraseSubTab = modelData.idx
                        }
                    }
                }
            }

            // ── Sub-tab 0: Independent Pet Chatter & Easter Eggs ──────────
            Column {
                visible: root.phraseSubTab === 0
                width: parent.width
                spacing: 10

                SectionCard {
                    Text {
                        text: root.isZh ? "宠物对话与彩蛋机制" : "Pet Chatter & Easter Eggs"
                        color: root.ink
                        font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                    }
                    ToggleRow {
                        label: root.isZh ? "角色专属人设台词（小黑猫 / 机器人 / 眼镜仔 / 小幽灵）" : "Character-specific persona lines"
                        checked: root.chatterDoc.enablePersonaLines
                        onToggled: v => {
                            const next = Chatter.normalizeChatterDoc(root.chatterDoc)
                            next.enablePersonaLines = v
                            root.saveChatterDoc(next)
                        }
                    }
                    ToggleRow {
                        label: root.isZh ? "时间、天气与听歌情境互动（午饭 / 周五 / 下雨 / 热机）" : "Time, weather & music context lines"
                        checked: root.chatterDoc.enableContextLines
                        onToggled: v => {
                            const next = Chatter.normalizeChatterDoc(root.chatterDoc)
                            next.enableContextLines = v
                            root.saveChatterDoc(next)
                        }
                    }
                    ToggleRow {
                        label: root.isZh ? "开启隐藏彩蛋（连击 3/5/7、10:24 等加密时刻、生气顺毛、随机赛博签）" : "Enable easter eggs (combos, magic clock times, fortune slips)"
                        checked: root.chatterDoc.enableEasterEggs
                        onToggled: v => {
                            const next = Chatter.normalizeChatterDoc(root.chatterDoc)
                            next.enableEasterEggs = v
                            root.saveChatterDoc(next)
                        }
                    }
                }

                SectionCard {
                    Row {
                        width: parent.width
                        Text {
                            width: parent.width - testChatterBtn.width
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.isZh
                                ? ("自定义趣味台词 (" + root.chatterDoc.customLines.length + " 条)")
                                : ("Custom Pet Lines (" + root.chatterDoc.customLines.length + ")")
                            color: root.ink
                            font { pixelSize: Math.round(13 * root.compactScale); weight: Font.Bold }
                        }
                        Rectangle {
                            id: testChatterBtn
                            width: testChatterLbl.implicitWidth + 14
                            height: 24; radius: 12
                            color: Qt.alpha(root.accent, 0.18)
                            Text {
                                id: testChatterLbl
                                anchors.centerIn: parent
                                text: root.isZh ? "试聊一句" : "Test Chat"
                                color: root.accent
                                font { pixelSize: Math.round(11 * root.compactScale); weight: Font.DemiBold }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.patchTop({ chatterTriggerSeq: Number(root.settings?.chatterTriggerSeq ?? 0) + 1 })
                            }
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: 4
                        Repeater {
                            model: [
                                { id: "all", zh: "全部", en: "All" },
                                { id: "cat", zh: "黑猫", en: "Kitty" },
                                { id: "robot", zh: "机器", en: "Bot" },
                                { id: "glasses", zh: "眼镜", en: "Specs" },
                                { id: "ghost", zh: "幽灵", en: "Ghost" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool sel: root.newChatterSkin === modelData.id
                                width: (parent.width - 16) / 5
                                height: 24; radius: 12
                                color: sel ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.08)
                                Text {
                                    anchors.centerIn: parent
                                    text: root.isZh ? modelData.zh : modelData.en
                                    color: sel ? "#ffffff" : root.ink
                                    font { pixelSize: Math.round(10 * root.compactScale); weight: Font.DemiBold }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.newChatterSkin = modelData.id
                                }
                            }
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: 6

                        TextField {
                            id: chatterInput
                            width: parent.width - addChatterBtn.width - 6
                            height: 34
                            color: root.ink
                            placeholderText: root.isZh ? "写一句宠物台词或梗，回车或点添加…" : "Add a fun pet line..."
                            placeholderTextColor: root.subInk
                            font.pixelSize: Math.round(12 * root.compactScale)
                            leftPadding: 10
                            rightPadding: 10
                            background: Rectangle {
                                radius: 10
                                color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.07)
                                border.width: 1
                                border.color: chatterInput.activeFocus ? root.accent : root.borderCol
                            }
                            onAccepted: addChatterBtn.submit()
                        }

                        Rectangle {
                            id: addChatterBtn
                            width: 56; height: 34; radius: 10
                            color: chatterInput.text.trim().length > 0 ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.10)
                            function submit() {
                                const txt = chatterInput.text.trim()
                                if (txt.length === 0) return
                                const nextDoc = Chatter.normalizeChatterDoc(root.chatterDoc)
                                nextDoc.customLines.push({
                                    id: "custom-chat-" + Date.now(),
                                    skin: root.newChatterSkin,
                                    text: txt,
                                    enabled: true
                                })
                                chatterInput.text = ""
                                root.saveChatterDoc(nextDoc)
                            }
                            Text {
                                anchors.centerIn: parent
                                text: root.isZh ? "添加" : "Add"
                                color: chatterInput.text.trim().length > 0 ? "#ffffff" : root.subInk
                                font { pixelSize: Math.round(11 * root.compactScale); weight: Font.Bold }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: addChatterBtn.submit()
                            }
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 5
                        Repeater {
                            model: root.chatterDoc.customLines
                            delegate: Rectangle {
                                required property var modelData
                                required property int index
                                width: parent.width
                                height: Math.max(30, chatterBody.implicitHeight + 10)
                                radius: 9
                                color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.05)

                                Row {
                                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 8 }
                                    spacing: 6

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: skinChip.implicitWidth + 8; height: 18; radius: 6
                                        color: Qt.alpha(root.accent, 0.16)
                                        Text {
                                            id: skinChip
                                            anchors.centerIn: parent
                                            text: modelData.skin
                                            color: root.accent
                                            font { pixelSize: Math.round(9 * root.compactScale); weight: Font.Bold }
                                        }
                                    }

                                    Text {
                                        id: chatterBody
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - skinChip.implicitWidth - delChatterBtn.width - 20
                                        text: modelData.text
                                        color: modelData.enabled ? root.ink : root.subInk
                                        wrapMode: Text.WordWrap
                                        font.pixelSize: Math.round(11 * root.compactScale)
                                    }

                                    Rectangle {
                                        id: delChatterBtn
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 22; height: 22; radius: 11
                                        color: Qt.rgba(0.94, 0.27, 0.27, 0.15)
                                        Text {
                                            anchors.centerIn: parent
                                            text: "×"
                                            color: "#ef4444"
                                            font { pixelSize: 13; weight: Font.Bold }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const nextDoc = Chatter.normalizeChatterDoc(root.chatterDoc)
                                                nextDoc.customLines.splice(index, 1)
                                                root.saveChatterDoc(nextDoc)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                SectionCard {
                    Text {
                        text: root.isZh ? "趣味词库 JSON 接口与热加载" : "Pet Chatter JSON Interface"
                        color: root.ink
                        font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                    }
                    Text {
                        width: parent.width
                        text: root.chatterFilePath
                        color: root.subInk
                        wrapMode: Text.WrapAnywhere
                        font.pixelSize: Math.round(10 * root.compactScale)
                    }
                    Text {
                        visible: root.chatterJsonErrorText.length > 0
                        width: parent.width
                        text: (root.isZh ? "JSON 解析错误（已保留上次有效词库）：" : "JSON parse error: ") + root.chatterJsonErrorText
                        color: "#ef4444"
                        wrapMode: Text.WordWrap
                        font.pixelSize: Math.round(11 * root.textScale)
                    }
                    Row {
                        width: parent.width
                        spacing: 6

                        Rectangle {
                            height: 28; radius: 14
                            width: openChatterJsonLbl.implicitWidth + 18
                            color: Qt.alpha(root.accent, 0.18)
                            Text {
                                id: openChatterJsonLbl
                                anchors.centerIn: parent
                                text: root.isZh ? "打开 JSON 编辑" : "Open JSON"
                                color: root.accent
                                font { pixelSize: Math.round(11 * root.compactScale); weight: Font.DemiBold }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.host && typeof root.host.invokeAction === "function") {
                                        root.host.invokeAction("shell.open-file", {
                                            cardId: root.host.cardId,
                                            fileName: "pet-chatter.json",
                                            defaultContent: Chatter.serializeChatterDocument(root.chatterDoc)
                                        })
                                    }
                                }
                            }
                        }

                        Rectangle {
                            height: 28; radius: 14
                            width: reloadChatterJsonLbl.implicitWidth + 18
                            color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.10)
                            Text {
                                id: reloadChatterJsonLbl
                                anchors.centerIn: parent
                                text: root.isZh ? "重新加载" : "Reload"
                                color: root.ink
                                font { pixelSize: Math.round(11 * root.compactScale); weight: Font.Medium }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.host && typeof root.host.reloadDataFile === "function")
                                        root.host.reloadDataFile("pet-chatter.json")
                                    root.reloadChatterDoc()
                                }
                            }
                        }

                        Rectangle {
                            height: 28; radius: 14
                            width: resetChatterJsonLbl.implicitWidth + 18
                            color: Qt.rgba(0.94, 0.27, 0.27, 0.14)
                            Text {
                                id: resetChatterJsonLbl
                                anchors.centerIn: parent
                                text: root.isZh ? "恢复默认" : "Reset"
                                color: "#ef4444"
                                font { pixelSize: Math.round(11 * root.compactScale); weight: Font.Medium }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.saveChatterDoc(Chatter.cloneDefaultChatterDoc())
                            }
                        }
                    }
                }
            }

            // ── Sub-tab 1: Eye-Care & Health Phrase Library ───────────────
            Column {
                visible: root.phraseSubTab === 1
                width: parent.width
                spacing: 10

            SectionCard {
                Text {
                    text: root.isZh ? "内置默认词库分类" : "Built-in Phrase Categories"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }

                Flow {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: [
                            { id: "eyecare", zh: "护眼远眺", en: "Eye Care" },
                            { id: "health", zh: "健康饮水", en: "Health" },
                            { id: "exercise", zh: "运动拉伸", en: "Exercise" },
                            { id: "casual", zh: "轻松陪伴", en: "Casual" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool on: root.phraseDoc.includeBuiltins[modelData.id] !== false
                            width: (parent.width - 6) / 2
                            height: 28
                            radius: 10
                            color: on ? Qt.alpha(root.accent, 0.16) : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.06)
                            border.width: 1
                            border.color: on ? Qt.alpha(root.accent, 0.45) : root.borderCol

                            Text {
                                anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                                text: (on ? "✓ " : "○ ") + (root.isZh ? modelData.zh : modelData.en)
                                color: on ? root.ink : root.subInk
                                font { pixelSize: Math.round(11 * root.compactScale); weight: on ? Font.DemiBold : Font.Normal }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const nextDoc = Phrases.normalizePhraseDoc(root.phraseDoc)
                                    nextDoc.includeBuiltins[modelData.id] = !on
                                    root.savePhraseDoc(nextDoc)
                                }
                            }
                        }
                    }
                }

                ToggleRow {
                    label: root.isZh ? "开启角色性格口癖（如喵~/[护眼协议]）" : "Character personality flavor"
                    checked: root.personalityEnabled
                    onToggled: v => root.patchTop({ personalityEnabled: v })
                }
                ToggleRow {
                    label: root.isZh ? "平时随机播报护眼/健康/运动贴士" : "Random idle wellness chatter"
                    checked: root.linkConfig.wellness.idleChatterEnabled
                    onToggled: v => root.patchLinkSection("wellness", { idleChatterEnabled: v })
                }
                StepperRow {
                    visible: root.linkConfig.wellness.idleChatterEnabled
                    label: root.isZh ? "随机播报间隔" : "Chatter interval"
                    unit: root.isZh ? "分钟" : "min"
                    value: root.linkConfig.wellness.idleChatterMinutes
                    minVal: 5; maxVal: 180; step: 5
                    onValueEdited: v => root.patchLinkSection("wellness", { idleChatterMinutes: v })
                }
            }

            SectionCard {
                Row {
                    width: parent.width
                    Text {
                        width: parent.width - testTipBtn.width
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.isZh ? ("自定义词条 (" + root.phraseDoc.customPhrases.length + " 条)") : ("Custom Phrases (" + root.phraseDoc.customPhrases.length + ")")
                        color: root.ink
                        font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                    }
                    Rectangle {
                        id: testTipBtn
                        width: testTipLbl.implicitWidth + 14
                        height: 24; radius: 12
                        color: Qt.alpha(root.accent, 0.18)
                        Text {
                            id: testTipLbl
                            anchors.centerIn: parent
                            text: root.isZh ? "试播一句" : "Test Tip"
                            color: root.accent
                            font { pixelSize: Math.round(11 * root.compactScale); weight: Font.DemiBold }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.patchTop({ tipTriggerSeq: Number(root.settings?.tipTriggerSeq ?? 0) + 1 })
                        }
                    }
                }

                // Category selector chips for new custom phrase
                Row {
                    width: parent.width
                    spacing: 5
                    Repeater {
                        model: [
                            { id: "eyecare", zh: "护眼", en: "Eye" },
                            { id: "health", zh: "健康", en: "Health" },
                            { id: "exercise", zh: "运动", en: "Move" },
                            { id: "casual", zh: "日常", en: "Casual" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool sel: root.newPhraseCat === modelData.id
                            width: (parent.width - 15) / 4
                            height: 24; radius: 12
                            color: sel ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.08)
                            Text {
                                anchors.centerIn: parent
                                text: root.isZh ? modelData.zh : modelData.en
                                color: sel ? "#ffffff" : root.ink
                                font { pixelSize: Math.round(10 * root.compactScale); weight: Font.DemiBold }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.newPhraseCat = modelData.id
                            }
                        }
                    }
                }

                // Add custom phrase input row
                Row {
                    width: parent.width
                    spacing: 6

                    TextField {
                        id: phraseInput
                        width: parent.width - addPhraseBtn.width - 6
                        height: 34
                        color: root.ink
                        placeholderText: root.isZh ? "输入自定义播报内容，回车或点添加…" : "Type a custom phrase..."
                        placeholderTextColor: root.subInk
                        font.pixelSize: Math.round(12 * root.compactScale)
                        leftPadding: 10
                        rightPadding: 10
                        background: Rectangle {
                            radius: 10
                            color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.07)
                            border.width: 1
                            border.color: phraseInput.activeFocus ? root.accent : root.borderCol
                        }
                        onAccepted: addPhraseBtn.submit()
                    }

                    Rectangle {
                        id: addPhraseBtn
                        width: 56; height: 34; radius: 10
                        color: phraseInput.text.trim().length > 0 ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.10)
                        function submit() {
                            const txt = phraseInput.text.trim()
                            if (txt.length === 0) return
                            const nextDoc = Phrases.normalizePhraseDoc(root.phraseDoc)
                            nextDoc.customPhrases.push({
                                id: "custom-" + Date.now(),
                                category: root.newPhraseCat,
                                text: txt,
                                scene: root.newPhraseCat === "exercise" ? ["longBreak", "idle"] : ["shortBreak", "longBreak", "idle"],
                                enabled: true
                            })
                            phraseInput.text = ""
                            root.savePhraseDoc(nextDoc)
                        }
                        Text {
                            anchors.centerIn: parent
                            text: root.isZh ? "添加" : "Add"
                            color: phraseInput.text.trim().length > 0 ? "#ffffff" : root.subInk
                            font { pixelSize: Math.round(11 * root.compactScale); weight: Font.Bold }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: addPhraseBtn.submit()
                        }
                    }
                }

                // Custom phrases list
                Column {
                    width: parent.width
                    spacing: 5
                    Repeater {
                        model: root.phraseDoc.customPhrases
                        delegate: Rectangle {
                            required property var modelData
                            required property int index
                            width: parent.width
                            height: Math.max(30, phraseBody.implicitHeight + 10)
                            radius: 9
                            color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.05)

                            Row {
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 8 }
                                spacing: 6

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: catChip.implicitWidth + 8; height: 18; radius: 6
                                    color: Qt.alpha(root.accent, 0.16)
                                    Text {
                                        id: catChip
                                        anchors.centerIn: parent
                                        text: modelData.category
                                        color: root.accent
                                        font { pixelSize: Math.round(9 * root.compactScale); weight: Font.Bold }
                                    }
                                }

                                Text {
                                    id: phraseBody
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - catChip.implicitWidth - delPhraseBtn.width - 20
                                    text: modelData.text
                                    color: modelData.enabled ? root.ink : root.subInk
                                    wrapMode: Text.WordWrap
                                    font.pixelSize: Math.round(11 * root.compactScale)
                                }

                                Rectangle {
                                    id: delPhraseBtn
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 22; height: 22; radius: 11
                                    color: Qt.rgba(0.94, 0.27, 0.27, 0.15)
                                    Text {
                                        anchors.centerIn: parent
                                        text: "×"
                                        color: "#ef4444"
                                        font { pixelSize: 13; weight: Font.Bold }
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const nextDoc = Phrases.normalizePhraseDoc(root.phraseDoc)
                                            nextDoc.customPhrases.splice(index, 1)
                                            root.savePhraseDoc(nextDoc)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // JSON file hot-reload card
            SectionCard {
                Text {
                    text: root.isZh ? "词库 JSON 接口与热加载" : "JSON Phrase File Interface"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                Text {
                    width: parent.width
                    text: root.phraseFilePath
                    color: root.subInk
                    wrapMode: Text.WrapAnywhere
                    font.pixelSize: Math.round(10 * root.compactScale)
                }
                Text {
                    visible: root.jsonErrorText.length > 0
                    width: parent.width
                    text: (root.isZh ? "JSON 解析错误（已保留上次有效词库）：" : "JSON parse error: ") + root.jsonErrorText
                    color: "#ef4444"
                    wrapMode: Text.WordWrap
                    font.pixelSize: Math.round(11 * root.textScale)
                }
                Row {
                    width: parent.width
                    spacing: 6

                    Rectangle {
                        height: 28; radius: 14
                        width: openJsonLbl.implicitWidth + 18
                        color: Qt.alpha(root.accent, 0.18)
                        Text {
                            id: openJsonLbl
                            anchors.centerIn: parent
                            text: root.isZh ? "打开 JSON 编辑" : "Open JSON"
                            color: root.accent
                            font { pixelSize: Math.round(11 * root.compactScale); weight: Font.DemiBold }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.host && typeof root.host.invokeAction === "function") {
                                    root.host.invokeAction("shell.open-file", {
                                        cardId: root.host.cardId,
                                        fileName: "phrases.json",
                                        defaultContent: Phrases.serializePhraseDocument(root.phraseDoc)
                                    })
                                }
                            }
                        }
                    }

                    Rectangle {
                        height: 28; radius: 14
                        width: reloadJsonLbl.implicitWidth + 18
                        color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.10)
                        Text {
                            id: reloadJsonLbl
                            anchors.centerIn: parent
                            text: root.isZh ? "重新加载" : "Reload"
                            color: root.ink
                            font { pixelSize: Math.round(11 * root.compactScale); weight: Font.Medium }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.host && typeof root.host.reloadDataFile === "function")
                                    root.host.reloadDataFile("phrases.json")
                                root.reloadPhraseDoc()
                            }
                        }
                    }

                    Rectangle {
                        height: 28; radius: 14
                        width: resetJsonLbl.implicitWidth + 18
                        color: Qt.rgba(0.94, 0.27, 0.27, 0.14)
                        Text {
                            id: resetJsonLbl
                            anchors.centerIn: parent
                            text: root.isZh ? "恢复默认" : "Reset"
                            color: "#ef4444"
                            font { pixelSize: Math.round(11 * root.compactScale); weight: Font.Medium }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.savePhraseDoc(Phrases.cloneDefaultPhraseDoc())
                        }
                    }
                }
            }
            }
        }

        // ══════════════════════════════════════════════════════════════════
        // Tab 2: 4-Widget Linked Broadcasts
        // ══════════════════════════════════════════════════════════════════
        Column {
            visible: root.activeTab === 2
            width: parent.width
            spacing: 10

            SectionCard {
                Text {
                    text: root.isZh ? "时钟与日程组件联动" : "Clock & Calendar"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                ToggleRow {
                    label: root.isZh ? "启用时钟与日程播报" : "Enable clock & calendar events"
                    checked: root.linkConfig.clock.enabled
                    onToggled: v => root.patchLinkSection("clock", { enabled: v })
                }
                ToggleRow {
                    visible: root.linkConfig.clock.enabled
                    label: root.isZh ? "整点报时（在槽位轻提示）" : "Hourly chime in slot"
                    checked: root.linkConfig.clock.hourlyChime
                    onToggled: v => root.patchLinkSection("clock", { hourlyChime: v })
                }
                ToggleRow {
                    visible: root.linkConfig.clock.enabled && root.linkConfig.clock.hourlyChime
                    label: root.isZh ? "整点同时弹出上方气泡" : "Also show popup callout on hour"
                    checked: root.linkConfig.clock.hourlyCallout
                    onToggled: v => root.patchLinkSection("clock", { hourlyCallout: v })
                }
                ToggleRow {
                    visible: root.linkConfig.clock.enabled
                    label: root.isZh ? "日出 / 日落时刻问候" : "Sunrise & sunset greetings"
                    checked: root.linkConfig.clock.sunEvents
                    onToggled: v => root.patchLinkSection("clock", { sunEvents: v })
                }
                ToggleRow {
                    visible: root.linkConfig.clock.enabled
                    label: root.isZh ? "临近日程气泡提醒" : "Upcoming calendar event callout"
                    checked: root.linkConfig.clock.pimReminders
                    onToggled: v => root.patchLinkSection("clock", { pimReminders: v })
                }
                StepperRow {
                    visible: root.linkConfig.clock.enabled && root.linkConfig.clock.pimReminders
                    label: root.isZh ? "日程提前提醒" : "Lead time"
                    unit: root.isZh ? "分钟" : "min"
                    value: root.linkConfig.clock.pimLeadMinutes
                    minVal: 1; maxVal: 60; step: 5
                    onValueEdited: v => root.patchLinkSection("clock", { pimLeadMinutes: v })
                }
                ToggleRow {
                    visible: root.linkConfig.clock.enabled
                    label: root.isZh ? "深夜劝睡与久坐提醒" : "Late-night & long-session alert"
                    checked: root.linkConfig.clock.lateNightAlert
                    onToggled: v => root.patchLinkSection("clock", { lateNightAlert: v })
                }
                StepperRow {
                    visible: root.linkConfig.clock.enabled && root.linkConfig.clock.lateNightAlert
                    label: root.isZh ? "深夜劝睡起始时间" : "Late-night start hour"
                    unit: ":00"
                    value: root.linkConfig.clock.lateNightHour
                    minVal: 20; maxVal: 23; step: 1
                    onValueEdited: v => root.patchLinkSection("clock", { lateNightHour: v })
                }
            }

            SectionCard {
                Text {
                    text: root.isZh ? "音乐组件联动" : "Music"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                ToggleRow {
                    label: root.isZh ? "启用音乐互动（戴耳机与切歌感知）" : "Enable music reactions"
                    checked: root.linkConfig.music.enabled
                    onToggled: v => root.patchLinkSection("music", { enabled: v })
                }
                ToggleRow {
                    visible: root.linkConfig.music.enabled
                    label: root.isZh ? "切歌时弹出上方短气泡（带控制按钮）" : "Show callout bubble on track change"
                    checked: root.linkConfig.music.trackChangeCallout
                    onToggled: v => root.patchLinkSection("music", { trackChangeCallout: v })
                }
                ToggleRow {
                    visible: root.linkConfig.music.enabled
                    label: root.isZh ? "听歌时支持点击右侧切歌词" : "Toggle lyrics on right-side click"
                    checked: root.linkConfig.music.showLyricsInSlot
                    onToggled: v => root.patchLinkSection("music", { showLyricsInSlot: v })
                }
                ToggleRow {
                    visible: root.linkConfig.music.enabled
                    label: root.isZh ? "连切多首触发小伴吐槽彩蛋" : "Rapid-skip easter egg"
                    checked: root.linkConfig.music.rapidSkipEasterEgg
                    onToggled: v => root.patchLinkSection("music", { rapidSkipEasterEgg: v })
                }
            }

            SectionCard {
                Text {
                    text: root.isZh ? "天气组件联动" : "Weather"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                ToggleRow {
                    label: root.isZh ? "启用天气联动（下雨撑伞等）" : "Enable weather reactions"
                    checked: root.linkConfig.weather.enabled
                    onToggled: v => root.patchLinkSection("weather", { enabled: v })
                }
                ToggleRow {
                    visible: root.linkConfig.weather.enabled
                    label: root.isZh ? "每日首次天气简报" : "Daily weather briefing"
                    checked: root.linkConfig.weather.dailyBriefing
                    onToggled: v => root.patchLinkSection("weather", { dailyBriefing: v })
                }
                ToggleRow {
                    visible: root.linkConfig.weather.enabled
                    label: root.isZh ? "变天降雨/雷雪时弹气泡带伞提醒" : "Rain/storm umbrella callout"
                    checked: root.linkConfig.weather.weatherChangeAlert
                    onToggled: v => root.patchLinkSection("weather", { weatherChangeAlert: v })
                }
                ToggleRow {
                    visible: root.linkConfig.weather.enabled
                    label: root.isZh ? "高低温提醒" : "Extreme temperature alert"
                    checked: root.linkConfig.weather.tempExtremeAlert
                    onToggled: v => root.patchLinkSection("weather", { tempExtremeAlert: v })
                }
                StepperRow {
                    visible: root.linkConfig.weather.enabled && root.linkConfig.weather.tempExtremeAlert
                    label: root.isZh ? "高温提醒阈值" : "High temp threshold"
                    unit: "°C"
                    value: root.linkConfig.weather.highTempC
                    minVal: 25; maxVal: 45; step: 1
                    onValueEdited: v => root.patchLinkSection("weather", { highTempC: v })
                }
                StepperRow {
                    visible: root.linkConfig.weather.enabled && root.linkConfig.weather.tempExtremeAlert
                    label: root.isZh ? "低温提醒阈值" : "Low temp threshold"
                    unit: "°C"
                    value: root.linkConfig.weather.lowTempC
                    minVal: -20; maxVal: 15; step: 1
                    onValueEdited: v => root.patchLinkSection("weather", { lowTempC: v })
                }
            }

            SectionCard {
                Text {
                    text: root.isZh ? "系统监控组件联动" : "System Monitor"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                ToggleRow {
                    label: root.isZh ? "启用系统状态播报" : "Enable system alerts"
                    checked: root.linkConfig.system.enabled
                    onToggled: v => root.patchLinkSection("system", { enabled: v })
                }
                ToggleRow {
                    visible: root.linkConfig.system.enabled
                    label: root.isZh ? "持续高温 / 高负载气泡预警" : "Sustained high temp / CPU callout"
                    checked: root.linkConfig.system.thermalAlert
                    onToggled: v => root.patchLinkSection("system", { thermalAlert: v })
                }
                StepperRow {
                    visible: root.linkConfig.system.enabled && root.linkConfig.system.thermalAlert
                    label: root.isZh ? "CPU 温度预警阈值" : "Temp threshold"
                    unit: "°C"
                    value: root.linkConfig.system.tempThresholdC
                    minVal: 60; maxVal: 100; step: 5
                    onValueEdited: v => root.patchLinkSection("system", { tempThresholdC: v })
                }
                StepperRow {
                    visible: root.linkConfig.system.enabled && root.linkConfig.system.thermalAlert
                    label: root.isZh ? "CPU 占用阈值" : "CPU threshold"
                    unit: "%"
                    value: root.linkConfig.system.cpuThresholdPct
                    minVal: 50; maxVal: 99; step: 5
                    onValueEdited: v => root.patchLinkSection("system", { cpuThresholdPct: v })
                }
                StepperRow {
                    visible: root.linkConfig.system.enabled && root.linkConfig.system.thermalAlert
                    label: root.isZh ? "高负载持续触发时长" : "Sustain duration"
                    unit: root.isZh ? "秒" : "s"
                    value: root.linkConfig.system.cpuSustainSeconds
                    minVal: 3; maxVal: 120; step: 3
                    onValueEdited: v => root.patchLinkSection("system", { cpuSustainSeconds: v })
                }
                ToggleRow {
                    visible: root.linkConfig.system.enabled
                    label: root.isZh ? "高温回落后播报降温" : "Report when cooled down"
                    checked: root.linkConfig.system.coolDownReport
                    onToggled: v => root.patchLinkSection("system", { coolDownReport: v })
                }
                StepperRow {
                    visible: root.linkConfig.system.enabled && root.linkConfig.system.coolDownReport
                    label: root.isZh ? "降温回落温度阈值" : "Cool-down temp"
                    unit: "°C"
                    value: root.linkConfig.system.coolDownTempC
                    minVal: 35; maxVal: 75; step: 5
                    onValueEdited: v => root.patchLinkSection("system", { coolDownTempC: v })
                }
                StepperRow {
                    visible: root.linkConfig.system.enabled
                    label: root.isZh ? "内存高占用预警" : "Memory alert"
                    unit: "%"
                    value: root.linkConfig.system.memThresholdPct
                    minVal: 60; maxVal: 99; step: 2
                    onValueEdited: v => root.patchLinkSection("system", { memThresholdPct: v })
                }
                StepperRow {
                    visible: root.linkConfig.system.enabled
                    label: root.isZh ? "磁盘高占用预警" : "Disk alert"
                    unit: "%"
                    value: root.linkConfig.system.diskThresholdPct
                    minVal: 70; maxVal: 99; step: 2
                    onValueEdited: v => root.patchLinkSection("system", { diskThresholdPct: v })
                }
            }
        }

        // ══════════════════════════════════════════════════════════════════
        // Tab 3: Companion Skins, Interactions & Quiet Hours
        // ══════════════════════════════════════════════════════════════════
        Column {
            visible: root.activeTab === 3
            width: parent.width
            spacing: 10

            SectionCard {
                Text {
                    text: root.isZh ? "选择角色" : "Choose Companion"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                Row {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: [
                            { id: "cat", zh: "小黑猫", en: "Kitty" },
                            { id: "robot", zh: "机器人", en: "Bot" },
                            { id: "glasses", zh: "眼镜仔", en: "Specs" },
                            { id: "ghost", zh: "小幽灵", en: "Ghost" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool sel: root.skin === modelData.id
                            width: (parent.width - 18) / 4
                            height: 30; radius: 15
                            color: sel ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.08)
                            Text {
                                anchors.centerIn: parent
                                text: root.isZh ? modelData.zh : modelData.en
                                color: sel ? "#ffffff" : root.ink
                                font { pixelSize: Math.round(11 * root.compactScale); weight: sel ? Font.Bold : Font.Medium }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.patchTop({ skin: modelData.id })
                            }
                        }
                    }
                }
            }

            SectionCard {
                Text {
                    text: root.isZh ? "互动手势" : "Interactions"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                Text {
                    width: parent.width
                    text: root.isZh
                        ? "• 轻抚头顶：左键按住小伴上半区头顶并左右来回揉 2 次，即可触发冒爱心与贴贴对话（生气时顺毛可触发傲娇彩蛋）\n• 连续狂戳 5 下：角色会生气皱眉并弹出傲娇抗议\n• 原地长按 0.6 秒 / 悬浮卡点「投喂」：抛入专属零食（小鱼干 / 100W快充 / 冰美式 / 月光棉花糖）触发丝滑投喂动画\n• 鼠标中键点击：直接抽一条 SSR 彩蛋（赛博运势签 / 骰子 / 硬币）\n• 快速大幅甩鼠标：触发蚊香眼头晕吐槽\n• 双击 / 右区点击：触发宠物对话与连击彩蛋，或快捷操作护眼与歌词"
                        : "• Pet head: press & hold left button on the upper head and rub left-right twice for hearts (calms grumpy mood)\n• Rapid 5x poke: triggers grumpy brows & protest easter egg\n• Hold 0.6s / Click Feed in popup: toss custom snack with smooth fly-chomp animation\n• Middle-click: draw an instant SSR fortune, dice, or coin-flip egg\n• Rapid wide shake: triggers spiral-eyed dizzy quip\n• Double-click / Right zone: pet chat & combo eggs, or quick eye-care/lyrics"
                    color: root.subInk
                    wrapMode: Text.WordWrap
                    lineHeight: 1.3
                    font.pixelSize: Math.round(11 * root.textScale)
                }
                Text {
                    text: root.isZh ? "双击小伴快捷动作" : "Double-click action"
                    color: root.ink
                    font { pixelSize: Math.round(12 * root.textScale); weight: Font.Medium }
                }
                Row {
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: [
                            { id: "chatter", zh: "趣味对话与彩蛋", en: "Pet Chat & Eggs" },
                            { id: "toggleTimer", zh: "启停护眼计时", en: "Toggle Timer" },
                            { id: "healthTip", zh: "护眼健康贴士", en: "Health Tip" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool sel: root.doubleClickAction === modelData.id
                            width: (parent.width - 12) / 3
                            height: 28; radius: 14
                            color: sel ? root.accent : Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.08)
                            Text {
                                anchors.centerIn: parent
                                text: root.isZh ? modelData.zh : modelData.en
                                color: sel ? "#ffffff" : root.ink
                                font { pixelSize: Math.round(11 * root.compactScale); weight: Font.Medium }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.patchTop({ doubleClickAction: modelData.id })
                            }
                        }
                    }
                }
            }

            SectionCard {
                Text {
                    text: root.isZh ? "免打扰与静音" : "Quiet Hours & Mute"
                    color: root.ink
                    font { pixelSize: Math.round(13 * root.textScale); weight: Font.Bold }
                }
                ToggleRow {
                    label: root.isZh ? "暂时静音所有小伴播报与提示音" : "Mute all buddy alerts & sounds"
                    checked: root.muted
                    onToggled: v => root.patchTop({ muted: v })
                }
                ToggleRow {
                    label: root.isZh ? "启用定时免打扰时段" : "Enable scheduled quiet hours"
                    checked: root.linkConfig.wellness.quietHoursEnabled
                    onToggled: v => root.patchLinkSection("wellness", { quietHoursEnabled: v })
                }
                StepperRow {
                    visible: root.linkConfig.wellness.quietHoursEnabled
                    label: root.isZh ? "免打扰开始时间（时）" : "Quiet start hour"
                    unit: ":00"
                    value: root.linkConfig.wellness.quietStartHour
                    minVal: 0; maxVal: 23; step: 1
                    onValueEdited: v => root.patchLinkSection("wellness", { quietStartHour: v })
                }
                StepperRow {
                    visible: root.linkConfig.wellness.quietHoursEnabled
                    label: root.isZh ? "免打扰结束时间（时）" : "Quiet end hour"
                    unit: ":00"
                    value: root.linkConfig.wellness.quietEndHour
                    minVal: 0; maxVal: 23; step: 1
                    onValueEdited: v => root.patchLinkSection("wellness", { quietEndHour: v })
                }
            }
        }
    }
}
