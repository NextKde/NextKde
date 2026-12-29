import QtQuick
import QtTest
import qs.desktop.modules.platform
import "."

TestCase {
    name: "DockTrash"

    function reply(operation, result) {
        const request = PlatformClient.pending.shift()
        verify(!!request)
        compare(request.operation, operation)
        request.callback({ ok: true, result })
    }

    function test_trashState() {
        compare(DockTrashService.hasItems, false)
        reply("file.trash-state", { hasItems: true })
        compare(DockTrashService.hasItems, true)
        PlatformClient.eventReceived("desktop.changed", {})
        compare(DockTrashService.hasItems, true)
        PlatformClient.eventReceived("file.trash-changed", { hasItems: false })
        compare(DockTrashService.hasItems, false)

        PlatformClient.transportChanged(false)
        PlatformClient.transportChanged(true)
        DockTrashService.celebrateDeposit()
        reply("file.trash-state", { hasItems: false })
        reply("file.trash-state", { hasItems: true })
        compare(DockTrashService.hasItems, true)

        DockTrashService.empty()
        reply("file.empty-trash", { emptied: true })
        compare(DockTrashService.emptying, false)
        reply("file.trash-state", { hasItems: true })
        compare(DockTrashService.hasItems, true)
        PlatformClient.eventReceived("file.trash-changed", { hasItems: false })
        DockTrashService.celebrateDeposit()
        reply("file.trash-state", { hasItems: false })
        compare(DockTrashService.hasItems, false)
        compare(PlatformClient.pending.length, 0)
    }
}
