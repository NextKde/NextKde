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
        const value = String(name || "").trim()
        if (!value)
            return false
        try {
            return String(Quickshell.iconPath(value, true) || "").length > 0
        } catch (error) {
            return false
        }
    }

    function themeIconSource(value) {
        const name = String(value || "").trim()
        if (!canResolveThemeIcon(name))
            return ""
        try {
            return String(Quickshell.iconPath(name, true) || "")
        } catch (error) {
            return ""
        }
    }

    function nameFromCandidates(candidateNames, fallbackName) {
        const values = typeof candidateNames === "string"
            ? [candidateNames] : (candidateNames || [])
        for (let index = 0; index < values.length; ++index) {
            const name = String(values[index] || "").trim()
            if (name && canResolveThemeIcon(name))
                return name
        }
        const fallback = String(
            fallbackName === undefined ? "image-missing" : fallbackName).trim()
        return fallback && canResolveThemeIcon(fallback) ? fallback : ""
    }

    function sourceFromCandidates(candidateNames, fallbackName) {
        const name = nameFromCandidates(candidateNames, fallbackName)
        return name ? themeIconSource(name) : ""
    }

    function source(role, state) {
        return sourceFromCandidates(candidates(role, state), "image-missing")
    }
}
