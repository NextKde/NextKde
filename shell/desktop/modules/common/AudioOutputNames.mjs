// Display-name resolution for PipeWire audio sinks and application streams.
//
// `pactl --format=json list sinks` (which the platform service parses) returns
// the literal string "(null)" as `description` for a non-ASCII sink name —
// a Chinese/Japanese/Russian device label turns into "(null)" in the UI even
// though the running PipeWire node still carries the original UTF-8 text.
// Quickshell's PipeWire service exposes that original text, so the name is
// resolved here, in pure functions the shell and its tests share.
//
// `list sink-inputs` loses application names the same way: 网易云音乐 becomes
// "(null)" in the per-application volume list.

export function isUsableAudioName(value) {
    if (typeof value !== "string")
        return false;
    const trimmed = value.trim();
    return trimmed.length > 0 && trimmed.toLowerCase() !== "(null)"
        && trimmed.toLowerCase() !== "null";
}

/**
 * @param nodes   Quickshell `Pipewire.nodes.values` (live node list)
 * @param output  platform reply entry: { name, description, isDefault }
 * @param fallbackLabel translated last-resort label
 */
export function resolveAudioOutputName(nodes, output, fallbackLabel) {
    const name = output?.name ?? "";
    const node = (nodes || []).find(item => item && item.isSink && item.name === name);
    const candidates = [node?.description, node?.nickname, output?.description, name];
    return candidates.find(isUsableAudioName) ?? fallbackLabel;
}

/**
 * @param nodes   Quickshell `Pipewire.nodes.values` (live node list); a node
 *                has properties only while a PwObjectTracker binds it
 * @param application platform reply entry: { id, name, percent, muted, icon }
 * @param fallbackLabel translated last-resort label
 */
export function resolveAudioApplicationName(nodes, application, fallbackLabel) {
    if (isUsableAudioName(application?.name))
        return application.name;
    // pipewire-pulse numbers sink inputs by the node's object.serial, not by
    // its reusable global id.
    const serial = String(application?.id ?? "");
    const node = (nodes || []).find(item => item && item.isStream
        && serial !== "" && String(item.properties?.["object.serial"] ?? "") === serial);
    const candidates = [node?.properties?.["application.name"],
        node?.properties?.["media.name"], node?.name];
    return candidates.find(isUsableAudioName) ?? fallbackLabel;
}
