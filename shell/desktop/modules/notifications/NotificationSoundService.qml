pragma Singleton
import QtQuick
import qs.desktop.modules.notifications

QtObject {
    id: service
    property double lastPlayTime: 0
    property bool _previewRequested: false
    property bool _previewPendingPlay: false

    // Default-off profiles never load QtMultimedia. Missing optional runtimes
    // disable only sound, even if the user explicitly enables the preference.
    property Loader backend: Loader {
        active: (NotificationPolicyService.ready && NotificationPolicyService.soundEnabled) || service._previewRequested
        source: Qt.resolvedUrl("NotificationAudioPlayer.qml")
        onLoaded: {
            service._syncBackend()
            if (service._previewPendingPlay) {
                service._previewPendingPlay = false
                service._startPreviewOnLoadedBackend()
            }
        }
        onStatusChanged: {
            if (status === Loader.Error) {
                console.warn("[NotificationSoundService] QtMultimedia backend unavailable")
                service._previewPendingPlay = false
                service._previewRequested = false
            }
        }
    }
    property Timer startupGuard: Timer { interval: 2000; running: true }
    property Connections policy: Connections {
        target: NotificationPolicyService
        function onDoNotDisturbEnabledChanged() {
            if (NotificationPolicyService.doNotDisturbEnabled && service.backend.item)
                service.backend.item.cancel()
        }
        function onCustomSoundPathChanged() { service._syncBackend() }
        function onSoundVolumeChanged() { service._syncBackend() }
    }
    property Connections backendBusyConn: Connections {
        target: service.backend.item
        enabled: service.backend.item !== null
        function onBusyChanged() {
            if (!service.backend.item.busy && service._previewRequested)
                service._previewRequested = false
        }
    }
    function _syncBackend() {
        if (!backend.item) return
        if ("customSoundPath" in backend.item)
            backend.item.customSoundPath = NotificationPolicyService.customSoundPath
        if ("volume" in backend.item)
            backend.item.volume = NotificationPolicyService.soundVolume
    }
    function _startPreviewOnLoadedBackend() {
        if (!backend.item) {
            _previewRequested = false
            return false
        }
        _syncBackend()
        backend.item.cancel()
        if (backend.item.play()) {
            lastPlayTime = Date.now()
            return true
        }
        _previewRequested = false
        return false
    }
    function preview() {
        if (!NotificationPolicyService.ready) return false
        if (backend.item)
            return _startPreviewOnLoadedBackend()
        _previewPendingPlay = true
        _previewRequested = true
        return true
    }
    function play(notification) {
        if (!notification || startupGuard.running || !NotificationPolicyService.ready
                || !NotificationPolicyService.soundEnabled
                || NotificationPolicyService.doNotDisturbEnabled
                || NotificationPolicyService.isBlocked(notification)) return
        const hints = notification.hints || ({})
        if (hints["suppress-sound"] === true || hints["suppress-sound"] === 1) return
        if (!backend.item || backend.item.busy) return

        // A bounded global cooldown coalesces bursts without an ever-growing
        // identity cache or a permanent ban on the last notification key.
        const now = Date.now()
        if (now - lastPlayTime < 600) return
        _syncBackend()
        if (backend.item.play()) lastPlayTime = now
    }
}
