// Which row the arrow keys land on. Items are the page entries ContextMenu
// draws: plain objects, or wrappers around a live QsMenuEntry in `entry`.

export function selectable(item) {
    if (!item)
        return false;
    const entry = item.entry ?? null;
    if (entry)
        return !entry.isSeparator && entry.enabled !== false && !!entry.text;
    return !item.separator && item.enabled !== false && !!item.label;
}

// The next selectable row from `current` in direction 1 or -1, wrapping at the
// ends. With no current row (-1) this is the first or the last one. Returns -1
// when nothing can be selected.
export function step(items, current, direction) {
    const count = items?.length ?? 0;
    let index = current >= 0 && current < count ? current : (direction > 0 ? -1 : count);
    for (let tried = 0; tried < count; ++tried) {
        index = (index + direction + count) % count;
        if (selectable(items[index]))
            return index;
    }
    return -1;
}
