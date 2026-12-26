// Freeze the intended targets before menu dismissal or a new desktop snapshot.
export function targets(entry, selection, directory) {
    if (!entry?.path)
        return directory ? [directory] : [];
    const selected = (selection || []).map(item => item?.path).filter(Boolean);
    return Array.from(new Set(selected.includes(entry.path) ? selected : [entry.path]));
}
