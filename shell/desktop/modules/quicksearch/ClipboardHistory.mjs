export function parseHistory(output, limit) {
    const entries = [];
    let truncated = false;
    for (const line of output.split("\n")) {
        if (!line)
            continue;
        if (entries.length >= limit) {
            truncated = true;
            break;
        }
        const tab = line.indexOf("\t");
        const preview = tab > 0 ? line.slice(tab + 1).trim() : "";
        if (!preview) {
            truncated = true;
            continue;
        }
        // Only cliphist's binary preview format identifies an image, not a filename.
        const isImage = /^\[\[ binary data .+ (png|jpe?g|gif|bmp|tiff?|webp) \d+x\d+ \]\]$/i.test(preview);
        entries.push({ id: line.slice(0, tab), preview, record: line, isImage });
    }
    return { entries, truncated };
}

export function clearAction(mode, count, pinnedOnly, query, truncated) {
    if (mode !== "clipboard" || count === 0 || pinnedOnly || query.trim())
        return "hidden";
    return truncated ? "confirm" : "clear";
}
