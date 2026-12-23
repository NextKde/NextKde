pragma Singleton

import QtQuick
import QtCore
import Quickshell
import qs.desktop.modules.common
import "WidgetLayout.mjs" as WidgetLayout

QtObject {
    id: service

    property int revision: 0
    readonly property var defaultSizes: ({
        clock: "small", weather: "medium", calendar: "medium", todo: "medium",
        system: "medium", activity: "medium", music: "medium"
    })
    readonly property var sizeOrder: WidgetLayout.sizeOrder
    readonly property var defaultOrder: [
        "clock", "weather", "calendar", "todo", "system", "activity", "music"
    ]
    property alias widgetScale: settings.widgetScale
    readonly property real referenceCellSize: settings.referenceCellSize
    readonly property string referenceOutput: settings.referenceOutput
    // Runtime diagnostics never enter persisted profiles, so screen hotplug
    // projects the saved layout without overwriting an unplugged screen.
    property var outputLayouts: ({})

    property Settings _settings: Settings {
        id: settings
        location: "file://" + Quickshell.stateDir + "/deskcenter-widgets.ini"
        category: "Widgets"
        property int schemaVersion: 3
        property string sizesJson: "{}"
        property string orderJson: "[]"
        property real widgetScale: 0.5
        property real referenceCellSize: 0
        property string referenceOutput: ""
        property string outputProfilesJson: "{}"
    }

    // QtCore.Settings batches property writes. Explicitly commit the current
    // values before sync, so a systemd SIGTERM just after a resize cannot
    // discard the final change while the deferred store timer is pending.
    function commitSettings() {
        for (const key of ["schemaVersion", "sizesJson", "orderJson", "widgetScale",
                "referenceCellSize", "referenceOutput", "outputProfilesJson"])
            settings.setValue(key, settings[key])
        settings.sync()
    }

    function parsedObject(raw) {
        try {
            const value = JSON.parse(raw)
            return value && !Array.isArray(value) && typeof value === "object" ? value : ({})
        } catch (_) { return ({}) }
    }

    function profiles() { return parsedObject(settings.outputProfilesJson) }
    function profileFor(output) { return profiles()[String(output)] || ({}) }
    function saveProfile(output, profile) {
        const all = profiles()
        all[String(output)] = profile
        settings.outputProfilesJson = JSON.stringify(all)
        settings.schemaVersion = 3
        service.commitSettings()
        revision++
    }

    function parsedSizes(output) {
        const base = parsedObject(settings.sizesJson)
        const local = output ? profileFor(output).sizes || ({}) : ({})
        return Object.assign(base, local)
    }

    function orderedIds(output) {
        let stored = []
        try { stored = JSON.parse(settings.orderJson) } catch (_) {}
        const local = output ? profileFor(output).order : null
        return WidgetLayout.normalizedOrder(local || stored, defaultOrder)
    }

    function moveWidget(widgetId, rawIndex, output) {
        const id = String(widgetId)
        if (defaultOrder.indexOf(id) < 0)
            return false
        const next = orderedIds(output).filter(candidate => candidate !== id)
        const index = Math.max(0, Math.min(next.length, Math.round(Number(rawIndex) || 0)))
        next.splice(index, 0, id)
        if (output) {
            const profile = profileFor(output)
            profile.order = next
            // A reorder is a fresh packing request for this output; explicit
            // manual positions otherwise take precedence over list order.
            profile.positions = ({})
            saveProfile(output, profile)
        } else {
            settings.orderJson = JSON.stringify(next)
            service.commitSettings()
            revision++
        }
        return true
    }

    function sizeFor(widgetId, output) {
        const sizes = parsedSizes(output)
        return WidgetLayout.normalizedSize(sizes[widgetId] ?? defaultSizes[widgetId] ?? "medium")
    }

    function setSize(widgetId, size, output) {
        if (defaultOrder.indexOf(String(widgetId)) < 0 || sizeOrder.indexOf(size) < 0)
            return false
        if (sizeFor(widgetId, output) === size)
            return false
        if (output) {
            const profile = profileFor(output)
            profile.sizes = Object.assign({}, profile.sizes || ({}))
            profile.sizes[widgetId] = size
            saveProfile(output, profile)
        } else {
            const sizes = parsedSizes()
            sizes[widgetId] = size
            settings.sizesJson = JSON.stringify(sizes)
            service.commitSettings()
            revision++
        }
        return true
    }

    function cycleSize(widgetId, output) {
        const current = sizeFor(widgetId, output)
        const next = sizeOrder[(sizeOrder.indexOf(current) + 1) % sizeOrder.length]
        setSize(widgetId, next, output)
        return next
    }

    function isExpanded(widgetId, output) { return sizeFor(widgetId, output) === "large" }
    function toggleExpanded(widgetId, output) {
        if (defaultOrder.indexOf(String(widgetId)) < 0) return false
        const current = sizeFor(widgetId, output)
        if (!output)
            return setSize(widgetId, current === "large" ? "medium" : "large")
        const profile = profileFor(output)
        profile.sizes = Object.assign({}, profile.sizes || ({}))
        profile.restoreSizes = Object.assign({}, profile.restoreSizes || ({}))
        if (current === "large")
            profile.sizes[widgetId] = WidgetLayout.normalizedSize(profile.restoreSizes[widgetId] || "medium")
        else {
            profile.restoreSizes[widgetId] = current
            profile.sizes[widgetId] = "large"
        }
        saveProfile(output, profile)
        return true
    }

    function hiddenWidgetsFor(output) {
        const local = output ? profileFor(output).hidden : null
        const fallback = AppearanceConfigService.hiddenDeskCenterWidgets
        return Array.isArray(local) ? local : fallback
    }
    function isWidgetVisible(widgetId, output) {
        return hiddenWidgetsFor(output).indexOf(String(widgetId)) < 0
    }
    function setWidgetVisible(widgetId, visible, output) {
        const id = String(widgetId)
        if (defaultOrder.indexOf(id) < 0 || isWidgetVisible(id, output) === visible)
            return false
        if (!output) {
            AppearanceConfigService.setDeskCenterWidgetVisible(id, visible)
            revision++
            return true
        }
        const profile = profileFor(output)
        profile.hidden = hiddenWidgetsFor(output).filter(candidate => candidate !== id)
        if (!visible)
            profile.hidden.push(id)
        saveProfile(output, profile)
        return true
    }

    function spanFor(widgetId, output) {
        return WidgetLayout.spanFor(widgetId, sizeFor(widgetId, output))
    }
    function positionsFor(output) { return profileFor(output).positions || ({}) }
    function setPosition(widgetId, column, row, columns, rows, output) {
        if (!output || defaultOrder.indexOf(String(widgetId)) < 0
                || ![column, row, columns, rows].every(Number.isFinite)
                || columns < 1 || rows < 1)
            return false
        const span = spanFor(widgetId, output)
        const profile = profileFor(output)
        profile.positions = Object.assign({}, profile.positions || ({}))
        profile.positions[widgetId] = {
            x: Math.max(0, Math.min(1, column / Math.max(1, columns - Math.min(span[0], columns)))),
            y: Math.max(0, Math.min(1, row / Math.max(1, rows - Math.min(span[1], rows))))
        }
        saveProfile(output, profile)
        return true
    }

    function setWidgetScale(value) {
        const next = WidgetLayout.normalizedScale(value)
        if (next === settings.widgetScale)
            return false
        settings.widgetScale = next
        service.commitSettings()
        revision++
        return true
    }

    function configureReferenceGrid(screen) {
        if (!screen || !(screen.width > 0) || !screen.name)
            return
        // Retain the reference connector's logical grid when it is unplugged.
        // Qt already gives logical dimensions; multiplying by devicePixelRatio
        // here would make cards grow on a mixed-DPI desktop.
        if (settings.referenceCellSize > 0 && settings.referenceOutput !== screen.name)
            return
        const next = Math.max(1, (screen.width - 16 - 90) / 10)
        if (Math.abs(settings.referenceCellSize - next) < 0.01
                && settings.referenceOutput === screen.name)
            return
        settings.referenceCellSize = next
        settings.referenceOutput = screen.name
        service.commitSettings()
        revision++
    }

    function registerOutputLayout(output, layout) {
        const next = Object.assign({}, outputLayouts)
        next[String(output)] = layout
        outputLayouts = next
    }
    function unregisterOutputLayout(output) {
        const next = Object.assign({}, outputLayouts)
        delete next[String(output)]
        outputLayouts = next
    }
    function snapshot() {
        return { widgetScale: settings.widgetScale, referenceCellSize: settings.referenceCellSize,
            referenceOutput: settings.referenceOutput, profiles: profiles(), layouts: outputLayouts }
    }
}
