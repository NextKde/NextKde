import QtQuick
import Quickshell
import Quickshell.Io
import qs.desktop.modules.notifications
import qs.desktop.modules.bar
import qs.desktop.modules.common
Scope {
    NotificationCenter {}
    IpcHandler {
        target: "notifications"
        function dnd(enabled: bool): void { ControlCenterService.doNotDisturbEnabled = enabled }
        function preference(key: string, value: bool): void { NotificationPolicyService.setPreference(key, value) }
        function customSound(path: string, name: string): bool { return NotificationPolicyService.setCustomSound(path, name) }
        function soundVolume(value: real): bool { return NotificationPolicyService.setSoundVolume(value) }
        function previewSound(): bool { return NotificationSoundService.preview() }
        function block(key: string, blocked: bool): void { NotificationPolicyService.setBlocked(key, blocked) }
        function clear(): void { NotificationHistoryService.clear(); AppNotificationService.clearAll() }
        function stats(): string {
            const rows = []
            for (let i=0; i<NotificationHistoryService.history.count; ++i) {
                const row = NotificationHistoryService.history.get(i)
                rows.push({id: row.notifId, key: row.historyKey, summary: row.summary, body: row.body})
            }
            return JSON.stringify({ready: NotificationPolicyService.ready, rows: rows,
                sources: NotificationPolicyService.sources, blocked: NotificationPolicyService.blockedKeys,
                prefs: {bannersEnabled: NotificationPolicyService.bannersEnabled, historyEnabled: NotificationPolicyService.historyEnabled, showPreview: NotificationPolicyService.showPreview, doNotDisturbEnabled: NotificationPolicyService.doNotDisturbEnabled},
                soundEnabled: NotificationPolicyService.soundEnabled,
                customSoundPath: NotificationPolicyService.customSoundPath,
                customSoundName: NotificationPolicyService.customSoundName,
                soundVolume: NotificationPolicyService.soundVolume,
                soundBackendLoaded: NotificationSoundService.backend.item !== null,
                soundBackendStatus: NotificationSoundService.backend.status,
                soundPlaying: NotificationSoundService.backend.item ? NotificationSoundService.backend.item.busy : false,
                soundPlays: ScreenLifecycle.testSoundCount,
                unread: AppNotificationService.unreadGroups,
                banners: ScreenLifecycle.testBannerCount, dnd: ControlCenterService.doNotDisturbEnabled})
        }
    }
}
