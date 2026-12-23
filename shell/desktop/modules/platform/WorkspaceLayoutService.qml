pragma Singleton
import QtQuick

// Bar and Dock publish independently; retain a complete layout for every
// connector so updates on one screen cannot erase another screen's margins.
QtObject {
    id: service
    property var outputLayouts: ({})
    property var _lastPayloads: ({})

    function _layoutFor(screen) {
        const name = String(screen?.name || "")
        const rect = { x: Number(screen?.x), y: Number(screen?.y),
            width: Number(screen?.width), height: Number(screen?.height) }
        if (!name || !(rect.width > 0) || !(rect.height > 0))
            return null
        return Object.assign({ outputName: name, barReservedHeight: 0,
            dockPosition: "bottom", dockRect: null, workspaceGap: 0 },
            service.outputLayouts[name] || {}, { outputRect: rect })
    }

    function _store(layout) {
        const next = Object.assign({}, service.outputLayouts)
        next[layout.outputName] = layout
        service.outputLayouts = next
        publishTimer.restart()
    }

    function updateBar(screen, reservedHeight) {
        const layout = _layoutFor(screen)
        if (!layout) return
        layout.barReservedHeight = Math.max(0, Number(reservedHeight) || 0)
        _store(layout)
    }

    function updateDock(screen, position, rect, gap) {
        const layout = _layoutFor(screen)
        if (!layout || !rect) return
        layout.dockPosition = String(position || "bottom")
        layout.dockRect = { x: Number(rect.x), y: Number(rect.y),
            width: Number(rect.width), height: Number(rect.height) }
        layout.workspaceGap = Math.max(0, Number(gap) || 0)
        _store(layout)
    }

    function clearBar(screen) { updateBar(screen, 0) }

    function _publish() {
        const sent = Object.assign({}, service._lastPayloads)
        for (const name of Object.keys(service.outputLayouts)) {
            const layout = service.outputLayouts[name]
            if (!layout.dockRect || !(layout.dockRect.width > 0)
                    || !(layout.dockRect.height > 0)) continue
            const serialized = JSON.stringify(layout)
            if (serialized === sent[name]) continue
            sent[name] = serialized
            PlatformClient.request("kwin.layout.update", layout, function(response) {
                if (!response?.ok) {
                    const retry = Object.assign({}, service._lastPayloads)
                    delete retry[name]
                    service._lastPayloads = retry
                    console.warn("[WorkspaceLayout] " + name + " update failed: "
                        + (response?.error?.message || "platform unavailable"))
                }
            })
        }
        service._lastPayloads = sent
    }

    property Timer publishTimer: Timer {
        interval: 24
        repeat: false
        onTriggered: service._publish()
    }
    property Connections transportConnection: Connections {
        target: PlatformClient
        function onTransportChanged(connected) {
            if (connected) {
                service._lastPayloads = ({})
                publishTimer.restart()
            }
        }
    }
}
