pragma Singleton

import QtQuick
import Quickshell
import "ShellIconMap.mjs" as IconMap

// Shared system-theme icon resolution boundary. This is the only QML file
// allowed to call Quickshell's icon-provider lookups so every surface gets the
// provider's QIcon::fromTheme() inheritance and system-fallback behavior.
QtObject {
    id: resolver

    function candidates(role, state) { return IconMap.themeCandidates(role, state) }

    function networkCandidates(connectionType, deviceState, signalStrength, limited) {
        return IconMap.networkCandidates(connectionType, deviceState, signalStrength, limited)
    }

    function canResolveThemeIcon(name) {
        return themeIconSource(name).length > 0
    }

    function themeIconSource(value) {
        const name = String(value || "").trim()
        if (!name)
            return ""
        try {
            return String(Quickshell.iconPath(name, true) || "")
        } catch (error) {
            return ""
        }
    }

    function resolveFromCandidates(candidateNames, fallbackName) {
        const values = typeof candidateNames === "string"
            ? [candidateNames] : (candidateNames || [])
        for (let index = 0; index < values.length; ++index) {
            const name = String(values[index] || "").trim()
            const source = themeIconSource(name)
            if (source)
                return { name: name, source: source }
        }
        const fallback = String(
            fallbackName === undefined ? "image-missing" : fallbackName).trim()
        const source = themeIconSource(fallback)
        return source ? { name: fallback, source: source } : null
    }

    function nameFromCandidates(candidateNames, fallbackName) {
        return resolveFromCandidates(candidateNames, fallbackName)?.name || ""
    }

    function sourceFromCandidates(candidateNames, fallbackName) {
        return resolveFromCandidates(candidateNames, fallbackName)?.source || ""
    }

    function source(role, state) {
        return sourceFromCandidates(candidates(role, state), "image-missing")
    }
}
