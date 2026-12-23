// Resolve one connector name per request; QScreen wrapper identity is irrelevant.
export function resolveOutput(screens, records, activeWindowId, pointer, primaryName, explicitName = "") {
    const available = (screens || []).filter(screen => screen?.name);
    const named = name => available.find(screen => screen.name === name);
    if (explicitName)
        return named(explicitName) ? { outputName: explicitName, source: "explicit" }
            : { outputName: "", source: "explicit", error: "Output is unavailable" };
    const active = (records || []).find(record => record.windowId === activeWindowId)
        || (records || []).find(record => record.active);
    const activeName = active?.screenName || active?.toplevel?.outputName || "";
    if (named(activeName))
        return { outputName: activeName, source: "active-window" };
    if (pointer && Number.isFinite(pointer.x) && Number.isFinite(pointer.y)) {
        const screen = available.find(screen => pointer.x >= screen.x && pointer.y >= screen.y
            && pointer.x < screen.x + screen.width && pointer.y < screen.y + screen.height);
        if (screen)
            return { outputName: screen.name, source: "pointer" };
    }
    if (named(primaryName))
        return { outputName: primaryName, source: "primary" };
    return available.length ? { outputName: available[0].name, source: "first-output" }
        : { outputName: "", source: "none", error: "No output is available" };
}
