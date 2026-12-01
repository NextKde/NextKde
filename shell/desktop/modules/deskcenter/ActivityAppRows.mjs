// Activity ledger rows outlive the applications they describe: the data
// service keeps today's totals (and the icon source captured while the app
// was foreground) until the day rolls over. These helpers decide which rows
// still describe a real app, and keep retired icon sources away from the
// widget renderer.

// DesktopEntries constructs its catalogue model before running the first
// (synchronous) scan. An empty catalogue is therefore loaded, not pending;
// testing its value count would keep every stale row forever on a clean
// system.
export function catalogIsLoaded(applications) {
    return applications !== null && applications !== undefined;
}

// A row survives only while the live catalogue still resolves it. A running
// window is not enough: the ledger should describe installed applications,
// not processes whose desktop entry was removed.
export function shouldKeepRow(hasEntry, catalogLoaded) {
    // Before the first desktop-entry scan nothing resolves; filtering then
    // would blank a ledger restored from an earlier session.
    if (!catalogLoaded) return true;
    return !!hasEntry;
}

// Quickshell answers an unknown `image://icon/<name>` with its missing-icon
// pixmap (a black/purple checkerboard), not an image error, so an Image can
// never detect it. Return an empty source instead and let the caller draw its
// letter badge.
export function usableIconSource(source, hasThemeIcon) {
    const value = String(source ?? "").trim();
    if (!value.startsWith("image://icon/")) return value;
    const spec = value.slice("image://icon/".length);
    const queryStart = spec.indexOf("?");
    const encodedName = queryStart >= 0 ? spec.slice(0, queryStart) : spec;
    const query = queryStart >= 0 ? spec.slice(queryStart + 1) : "";

    // The provider also accepts absolute files, Qt resources and explicit
    // path queries. Those are renderable even when the first segment is not a
    // theme icon name.
    if (encodedName.startsWith("/") || encodedName.startsWith(":/")
            || encodedName.startsWith("qrc:") || encodedName.startsWith("file:")
            || queryParameter(query, "path"))
        return value;

    let name = "";
    try {
        name = decodeURIComponent(encodedName);
    } catch (error) {
        return "";
    }
    if (name.startsWith("/") || name.startsWith(":/")
            || name.startsWith("qrc:") || name.startsWith("file:"))
        return value;

    // A valid fallback lets the provider render the icon even when the
    // requested theme name is gone.
    const fallback = queryParameter(query, "fallback");
    if (fallback && hasThemeIcon(fallback)) return value;
    return name && hasThemeIcon(name) ? value : "";
}

function queryParameter(query, wanted) {
    const fields = query.split("&");
    for (let i = 0; i < fields.length; ++i) {
        const field = fields[i];
        const separator = field.indexOf("=");
        const rawKey = separator >= 0 ? field.slice(0, separator) : field;
        let key = "";
        try {
            key = decodeURIComponent(rawKey);
        } catch (error) {
            continue;
        }
        if (key !== wanted) continue;
        const rawValue = separator >= 0 ? field.slice(separator + 1) : "";
        try {
            return decodeURIComponent(rawValue);
        } catch (error) {
            return "";
        }
    }
    return "";
}
