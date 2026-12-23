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
// never detect it. Normalize and validate every source before it reaches the
// widget renderer, and let the caller draw its badge when no source survives.
export function usableIconSource(source, resolvesIcon) {
    const value = String(source ?? "").trim();
    if (!value) return "";
    if (!value.startsWith("image://icon/")) return normalizedDirectSource(value, resolvesIcon);

    const spec = value.slice("image://icon/".length);
    const queryStart = spec.indexOf("?");
    const encodedName = queryStart >= 0 ? spec.slice(0, queryStart) : spec;
    const query = queryStart >= 0 ? spec.slice(queryStart + 1) : "";
    if (!encodedName) return "";

    let name = "";
    try {
        name = decodeURIComponent(encodedName);
    } catch (error) {
        return "";
    }
    if (!name) return "";

    // Only a provider wrapper around an absolute path can bypass theme-name
    // validation. Requiring the literal leading slash prevents encoded
    // delimiters from turning a malformed theme name into a path.
    if (encodedName.startsWith("/")) {
        if (queryStart >= 0 || !name.startsWith("/") || name.startsWith("//"))
            return "";
        return resolves(name, resolvesIcon) ? value : "";
    }

    if (queryStart >= 0 && !validateFallbackQuery(query))
        return "";
    let fallback = "";
    if (queryStart >= 0) {
        try {
            fallback = decodeURIComponent(query.slice("fallback=".length));
        } catch (error) {
            return "";
        }
        if (!isThemeName(fallback)) return "";
    }
    if (!isThemeName(name)) return "";

    // A syntactically valid fallback may itself be absent when the primary
    // theme name resolves. Otherwise at least one of the two must resolve.
    if (resolves(name, resolvesIcon)) return value;
    return fallback && resolves(fallback, resolvesIcon) ? value : "";
}

function normalizedDirectSource(value, resolvesIcon) {
    if (value.startsWith(":/") || /^[a-z][a-z0-9+.-]*:/i.test(value))
        return value;
    if (value.startsWith("/"))
        return resolves(value, resolvesIcon) ? "image://icon/" + value : "file://" + value;
    return resolves(value, resolvesIcon) ? "image://icon/" + value : "";
}

function validateFallbackQuery(query) {
    if (!query.startsWith("fallback=") || query.includes("&"))
        return false;
    return query.length > "fallback=".length;
}

function isThemeName(value) {
    return value.length > 0 && !/[/:?#&]/.test(value);
}

function resolves(value, resolvesIcon) {
    if (typeof resolvesIcon !== "function")
        return false;
    try {
        return !!resolvesIcon(value);
    } catch (error) {
        return false;
    }
}
