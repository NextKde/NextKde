import { catalog as zh } from "../../../shared/qml/i18n/ZhCatalog.mjs";

export function toList(value) {
    if (value == null || typeof value === "string" || typeof value.length !== "number")
        return [];
    return Array.prototype.slice.call(value);
}

// Returns English source strings; the view passes them to I18n.tr(), so they
// follow a language change. An unknown code keeps the daemon's own reason.
// Non-UI consumers historically receive a Chinese explanation.
export function friendlyReason(code, rawReason) {
    const source = reasonSource(code, rawReason);
    return Object.prototype.hasOwnProperty.call(zh, source) ? zh[source] : source;
}

export function reasonSource(code, rawReason) {
    switch (String(code ?? "")) {
    case "sdk-too-old":
        return "This widget is too old for this version of KOS. Update the widget.";
    case "sdk-too-new":
        return "This widget was made for a newer version of KOS.";
    case "api-too-old":
        return "This widget needs features from a newer version of KOS. Update KOS first.";
    case "missing-entry":
        return "An entry file (Widget.qml or Snapshot.qml) is missing, or it is a symlink, which is not allowed.";
    case "invalid-json":
        return "metadata.json has a syntax error and cannot be read.";
    case "missing-metadata":
        return "The widget has no valid metadata.json.";
    case "broken-root":
        return "The widget folder is damaged or its symlink is broken.";
    case "invalid-id":
        return "The widget folder name is not a reverse-domain ID, such as com.example.widget.";
    case "invalid-metadata":
        return "A required field in metadata.json is missing or malformed.";
    default:
        return String(rawReason || "The widget did not pass validation.");
    }
}

export function collectUnavailableDesktopInstances(
    retiredRecords,
    catalog,
    activeStyle,
    invalidPackages,
    trippedPackages
) {
    const retired = toList(retiredRecords);
    if (retired.length === 0) return [];
    const catalogList = toList(catalog);
    const invalidList = toList(invalidPackages);
    const trippedList = toList(trippedPackages);
    const out = [];

    for (const record of retired) {
        if (!record || !record.id || !record.packageId) continue;
        const pkgId = String(record.packageId);
        const entry = catalogList.find(item => item && String(item.id ?? "") === pkgId);
        // Valid packages parked solely because the user switched between
        // Material and macOS styles are not broken or unavailable.
        if (entry && entry.available === true && String(entry.style ?? "") !== String(activeStyle ?? ""))
            continue;

        const invalid = invalidList.find(item => item && String(item.id ?? "") === pkgId);
        if (invalid) {
            out.push({
                id: String(record.id),
                packageId: pkgId,
                code: String(invalid.code ?? "invalid"),
                summary: reasonSource(invalid.code, invalid.reason)
            });
            continue;
        }

        const tripped = trippedList.find(item => item && String(item.id ?? "") === pkgId);
        if (tripped) {
            out.push({
                id: String(record.id),
                packageId: pkgId,
                code: "crashed",
                summary: "Paused because the last load crashed the desktop"
            });
            continue;
        }

        out.push({
            id: String(record.id),
            packageId: pkgId,
            code: "missing",
            summary: "This widget was not found. It may have been uninstalled or moved."
        });
    }
    return out;
}
