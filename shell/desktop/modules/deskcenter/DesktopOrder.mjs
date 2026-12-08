// Use the same label for the grid and Arrange by Name.
export function visibleDesktopName(entry, showExtensions) {
    if (entry?.kind === "launcher" && entry.title)
        return entry.title;

    const name = entry?.title || entry?.name || entry?.path?.split("/").pop() || "";
    if (showExtensions || entry?.kind === "folder")
        return name;
    const extensionIndex = name.lastIndexOf(".");
    return extensionIndex > 0 ? name.slice(0, extensionIndex) : name;
}

export function compareVisibleNames(left, right, showExtensions) {
    return visibleDesktopName(left, showExtensions).localeCompare(
        visibleDesktopName(right, showExtensions));
}
