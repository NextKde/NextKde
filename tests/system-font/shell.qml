import QtQuick
import Quickshell
import qs.desktop.modules.common
import qs.desktop.modules.dock
import qs.desktop.modules.bar

// Verify the default and live General font bindings without an opt-in.
Item {
    id: root

    width: 420
    height: 220

    property var failures: []
    property int stage: 0
    readonly property string customFamily: Qt.fontFamilies()[0]

    function check(name, condition, actual) {
        if (condition)
            return
        failures.push(name + (actual === undefined ? "" : " [got " + actual + "]"))
    }

    // One representative of each role the shell binds.
    Text { id: textRole; font.pixelSize: 13; font.weight: Font.DemiBold; font.family: AppearanceTokens.typography.textFamily; text: "x" }
    Text { id: displayRole; font.family: AppearanceTokens.typography.displayFamily; text: "1" }
    Text { id: chainRole; font.family: AppearanceTokens.typography.displayChain; text: "y" }
    Text { id: emojiRole; font.family: AppearanceTokens.typography.emojiFamily; text: "z" }
    // A shipping consumer, so the fixture also notices a surface that stops
    // reading the token even though the token itself still resolves.
    UsageRing { id: ring; value: 0.5; label: "CPU" }

    ShellText {
        id: scaled
        text: "测试 Aa 日本語"
        font.pixelSize: AppearanceTokens.typography.px(13)
        font.family: AppearanceTokens.typography.textFamily
    }

    Timer {
        interval: 150
        repeat: true
        running: true
        onTriggered: {
            // The FileView is asynchronous: wait for the real kdeglobals read so
            // the "on" state is checked against the family the file names.
            if (!SystemFontService.loaded)
                return
            root.stage++
            if (root.stage === 1 || root.stage === 2) {
                const expected = root.stage === 1 ? "Maple Mono NF CN" : "Inter"
                root.check("text follows General font by default", textRole.font.family === expected, textRole.font.family)
                root.check("display follows General font", displayRole.font.family === expected, displayRole.font.family)
                root.check("chain follows General font", chainRole.font.family === expected, chainRole.font.family)
                root.check("emoji stays independent", emojiRole.font.family === "Noto Color Emoji", emojiRole.font.family)
                function checkText(item) {
                    if (item.text !== undefined && item.font !== undefined)
                        root.check("UsageRing follows General font", item.font.family === expected, item.font.family)
                    for (const child of item.children || []) checkText(child)
                }
                checkText(ring)
                SystemFontService.applyConfig(root.stage === 1 ? "[General]\nfont=Inter,10\n" : "[General]\n")
                return
            }
            if (root.stage === 3) {
                root.check("removing font clears the stale family", SystemFontService.fontSpec === "")
                root.check("missing font uses Qt fallback", textRole.font.family === Qt.application.font.family, textRole.font.family)
                root.check("default logical pixels", scaled.font.pixelSize === 13)
                AppearanceConfigService.textScale = 1.5
                AppearanceConfigService.desktopFontFamily = root.customFamily
                return
            }
            if (root.stage === 4) {
                root.check("desktop override is applied", textRole.font.family === root.customFamily, textRole.font.family)
                root.check("logical pixels rounded once", scaled.font.pixelSize === 20)
                root.check("changing size keeps native rendering", scaled.renderType === Text.NativeRendering)
                root.check("override preserves size", textRole.font.pixelSize === 13)
                root.check("override preserves weight", textRole.font.weight === Font.DemiBold)
                SystemFontService.applyConfig("[General]\nfont=Inter,18\n")
                return
            }
            if (root.stage === 5) {
                root.check("system changes do not replace a desktop override", textRole.font.family === root.customFamily)
                root.check("system pt stays independent", scaled.font.pixelSize === 20)
                AppearanceConfigService.textScale = 1
                AppearanceConfigService.desktopFontFamily = ""
                return
            }
            if (root.stage === 6) {
                root.check("reset restores logical pixels", scaled.font.pixelSize === 13)
                root.check("clearing override follows the latest General font", textRole.font.family === "Inter")
                AppearanceConfigService.desktopFontFamily = "NextKde definitely missing font 987654"
                return
            }
            if (root.stage >= 7) {
                root.check("uninstalled override falls back", textRole.font.family === "Inter", textRole.font.family)
                root.check("emoji stays independent of overrides", emojiRole.font.family === "Noto Color Emoji")
                root.scale = 0.95
                root.check("ancestor scaling enables distance fields", scaled.renderType === Text.QtRendering)
                root.scale = 1
                root.rotation = 1
                root.check("ancestor rotation enables distance fields", scaled.renderType === Text.QtRendering)
                // Detach while the engine is still running. Quickshell interrupts
                // JavaScript before it tears down the root's children.
                scaled.parent = null
                root.check("detached text returns to native rendering", scaled.renderType === Text.NativeRendering)
                if (root.failures.length > 0)
                    console.error("FONT_FAIL: " + root.failures.join("; "))
                else
                    console.error("FONT_PASS")
                Qt.callLater(Qt.quit)
            }
        }
    }

    Timer {
        interval: 9000
        running: true
        onTriggered: {
            console.error("FONT_FAIL: timeout after stage " + root.stage
                + (root.failures.length > 0 ? " (" + root.failures.join("; ") + ")" : ""))
            Qt.quit()
        }
    }
}
