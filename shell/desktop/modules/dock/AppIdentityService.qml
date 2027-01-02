pragma Singleton
import QtQuick
import Quickshell
import qs.desktop.modules.common
import "ProcessIdentity.mjs" as ProcessIdentity

// AppIdentityService — the single identity boundary for applications.
//
// Persistent configuration stores canonical desktop IDs (for example
// "code.desktop"). Runtime window providers may expose a different raw value
// (for example "Code" or "code"). Every consumer must resolve through this
// service instead of comparing provider-specific strings directly.

QtObject {
    id: svc

    property var _cache: ({})
    // Consumers use this explicit revision to rebuild after asynchronous
    // DesktopEntries or icon override changes. Cache mutation alone is easy
    // to miss when the cache is already empty.
    property int revision: 0

    function _key(value) {
        return String(value ?? "").trim().toLowerCase();
    }

    // Normalized comparison key. This is not persisted; desktopId is.
    function normalize(value) {
        return AppPresentationService.normalize(value);
    }

    function _iconPath(candidate) {
        // Identity matching chooses an entry; presentation owns every icon
        // lookup so Dock, QuickSearch, notifications and AppLauncher render
        // the exact same source for that entry or custom image.
        return AppPresentationService.iconSource(candidate);
    }

    function _candidates(rawId) {
        const values = [];
        const raw = String(rawId ?? "").trim();
        const withoutInstance = raw.replace(/<\d+>$/, "");

        function append(value) {
            const candidate = String(value ?? "").trim();
            if (candidate && values.indexOf(candidate) < 0)
                values.push(candidate);
        }

        append(raw);
        append(withoutInstance);
        const snapshot = values.slice();
        for (let i = 0; i < snapshot.length; i++) {
            const candidate = snapshot[i];
            if (/\.desktop$/i.test(candidate))
                append(candidate.replace(/\.desktop$/i, ""));
            else
                append(candidate + ".desktop");
        }
        return values;
    }

    function _normalizedLookup(value) {
        return normalize(value);
    }

    function _entryHasIcon(entry) {
        return !!_iconPath(entry?.icon ?? "");
    }

    // Window app IDs do not always equal the desktop filename. For example,
    // CC Switch may expose "cc-switch" while its desktop entry is
    // "com.ccswitch.desktop.desktop" and its startup class is "cc-switch".
    // Keep startupClass/id matching as a final fallback, but prefer entries
    // that actually provide a usable icon.
    function _scoreEntry(entry, lookup, normalizedLookup) {
        if (!entry || !_entryHasIcon(entry))
            return -1;

        const startup = String(entry.startupClass ?? "").toLowerCase();
        const id = String(entry.id ?? "").toLowerCase();
        const normalizedId = _normalizedLookup(entry.id);
        const normalizedStartup = _normalizedLookup(entry.startupClass);
        let score = -1;

        if (startup && startup === lookup)
            score = 500;
        else if (id && id === lookup)
            score = 400;
        else if (normalizedStartup && normalizedStartup === normalizedLookup)
            score = 350;
        else if (normalizedId && normalizedId === normalizedLookup)
            score = 300;
        else if (normalizedId && normalizedLookup
                 && (normalizedId.indexOf(normalizedLookup) >= 0
                     || normalizedLookup.indexOf(normalizedId) >= 0))
            score = 150;

        if (score < 0)
            return -1;
        score += 50;
        if (!entry.noDisplay)
            score += 5;
        return score;
    }

    // Proton supplies the game number in the window class. Desktop entries
    // carry it in a URI argument, including when launched through Flatpak.
    function _steamGameEntry(rawId, entries) {
        const game = /^steam_app_(\d+)$/i.exec(rawId)
        if (!game)
            return null
        let match = null
        for (let i = 0; i < entries.length; i++) {
            const command = entries[i]?.command
            for (let j = 0; j < (command?.length ?? 0); j++) {
                const link = /^steam:\/\/(?:rungameid|run|launch)\/(\d+)(?:[/?#]|$)/i.exec(command[j])
                if (!link || link[1] !== game[1])
                    continue
                if (match)
                    return null
                match = entries[i]
                break
            }
        }
        return match
    }

    function _findEntry(rawId, processHints) {
        const candidates = _candidates(rawId);

        // Exact IDs are authoritative.
        for (let i = 0; i < candidates.length; i++) {
            try {
                const entry = DesktopEntries.byId(candidates[i]);
                if (entry)
                    return entry;
            } catch (e) {}
        }

        const entries = DesktopEntries.applications?.values || [];
        const game = _steamGameEntry(rawId, entries);
        if (game)
            return game;

        // Quickshell's heuristic lookup handles common startup/app ID forms.
        // Keep a no-icon result only as a final fallback: handler desktop
        // files (such as cc-switch-handler.desktop) can otherwise shadow the
        // real application entry that contains the icon.
        let heuristicWithoutIcon = null;
        for (let i = 0; i < candidates.length; i++) {
            try {
                const entry = DesktopEntries.heuristicLookup(candidates[i]);
                if (entry) {
                    if (_entryHasIcon(entry))
                        return entry;
                    if (!heuristicWithoutIcon)
                        heuristicWithoutIcon = entry;
                }
            } catch (e) {}
        }

        // Compare normalized desktop IDs. This covers values such as "Code"
        // vs "code.desktop" when the provider changes capitalization or
        // punctuation.
        const wanted = normalize(rawId);
        for (let i = 0; i < entries.length; i++) {
            const entry = entries[i];
            if (entry && normalize(entry.id) === wanted)
                return entry;
        }

        // Last resort: restore the startupClass/id fuzzy matching used by the
        // original resolver. This is important for XWayland and apps whose
        // desktop filename is vendor-prefixed (for example CC Switch).
        const lookup = _key(rawId).replace(/\.desktop$/i, "");
        const normalizedLookup = _normalizedLookup(rawId);
        let bestEntry = null;
        let bestScore = -1;
        for (let i = 0; i < entries.length; i++) {
            const score = _scoreEntry(entries[i], lookup, normalizedLookup);
            if (score > bestScore) {
                bestEntry = entries[i];
                bestScore = score;
            }
        }
        if (bestEntry && bestScore >= 0)
            return bestEntry;

        // The reported app id is not always recoverable from an installed entry
        // (see ProcessIdentity.mjs), and the process is the last thing left that
        // knows the truth. Deliberately last: an app that already resolves must
        // keep resolving exactly the way it did.
        const byProcess = _processEntry(processHints);
        if (byProcess)
            return byProcess;

        if (heuristicWithoutIcon)
            return heuristicWithoutIcon;
        return null;
    }

    // `Array.isArray` is false for every QML `list<T>` handed across the JS
    // boundary (DesktopEntries.applications.values arrives as a V4Sequence), so
    // an array literal cannot be used as the guard here: it would fail open and
    // silently disable the caller. Duck-type the sequence instead.
    function _isSequence(value) {
        return !!value && typeof value === "object"
            && typeof value.length === "number" && value.length >= 0;
    }

    function _processEntry(processHints) {
        if (!_isSequence(processHints) || !processHints.length)
            return null;
        const entries = DesktopEntries.applications?.values || [];
        return ProcessIdentity.matchEntryByHints(entries, processHints,
            value => normalize(value), entry => _entryHasIcon(entry));
    }

    function _canonicalId(rawId, entry) {
        const value = String(entry?.id ?? rawId ?? "")
            .trim()
            .replace(/<\d+>$/, "");
        if (!value)
            return "";
        return /\.desktop$/i.test(value) ? value : value + ".desktop";
    }

    // The process hint belongs in the cache key: a window normally resolves once
    // before its probe returns, and that early result must not be reused after
    // the real process name arrives.
    function _hintKey(processHints) {
        if (!_isSequence(processHints) || !processHints.length)
            return "";
        const parts = [];
        for (let i = 0; i < processHints.length; i++) {
            const value = normalize(processHints[i]);
            if (value)
                parts.push(value);
        }
        return parts.join("+");
    }

    function resolve(rawId, processHints) {
        const raw = String(rawId ?? "").trim();
        const hintKey = _hintKey(processHints);
        const cacheKey = hintKey ? _key(raw) + "|" + hintKey : _key(raw);
        if (cacheKey && svc._cache[cacheKey])
            return svc._cache[cacheKey];

        const entry = _findEntry(raw, processHints);
        const desktopId = _canonicalId(raw, entry);
        // The runtime provider may call this app "Code" while its desktop
        // entry is code.desktop. Resolve that alias here, then use the shared
        // presentation contract for names/icons/custom user edits.
        const presentation = AppPresentationService.descriptor(entry, raw);
        const presentationOverride = AppPresentationService.overrideFor(desktopId, raw);
        // A matched entry's icon is the first fallback. The generic icon must
        // never enter this list: it is always non-empty, so it would win the loop
        // below and every unmatched window would paint the generic icon even
        // when the app id itself resolves in the icon theme.
        const iconCandidates = [presentationOverride.icon,
                                entry ? presentation.defaultIcon : "", raw];
        const candidates = _candidates(raw);
        for (let i = 0; i < candidates.length; i++)
            iconCandidates.push(candidates[i].replace(/\.desktop$/i, ""));

        let icon = "";
        for (let i = 0; i < iconCandidates.length; i++) {
            icon = _iconPath(iconCandidates[i]);
            if (icon)
                break;
        }
        const hasPreferredIcon = !!icon;
        if (!icon)
            icon = _iconPath("application-x-executable");

        const result = {
            desktopId: desktopId,
            hasDesktopEntry: !!entry,
            isTerminal: Array.from(entry?.categories ?? []).includes("TerminalEmulator"),
            desktopEntryNoDisplay: !!entry?.noDisplay,
            normalizedId: normalize(desktopId),
            rawAppId: raw,
            name: presentationOverride.name || presentation.defaultName,
            iconSource: icon,
            hasIconOverride: !!_iconPath(presentationOverride.icon),
            hasPreferredIcon: hasPreferredIcon,
        };
        if (cacheKey)
            svc._cache[cacheKey] = result;
        return result;
    }

    function canonicalId(rawId) {
        return resolve(rawId).desktopId;
    }

    function sameApp(left, right) {
        const a = typeof left === "object" ? left.desktopId : canonicalId(left);
        const b = typeof right === "object" ? right.desktopId : canonicalId(right);
        return !!a && !!b && normalize(a) === normalize(b);
    }

    function clearCache() {
        svc._cache = ({});
        svc.revision++;
    }

    // DesktopEntries emits several model updates while it scans installed
    // .desktop files. A cache clear causes WindowService to rebuild every
    // live window, so coalesce that burst into one post-scan refresh instead
    // of competing with notification entrance animations on the UI thread.
    property Timer _desktopEntryRefreshTimer: Timer {
        interval: 180
        repeat: false
        onTriggered: svc.clearCache()
    }

    property Connections _desktopEntryConnections: Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            svc._desktopEntryRefreshTimer.restart();
        }
    }

    property Connections _presentationConnections: Connections {
        target: AppPresentationService
        function onRevisionChanged() {
            // Re-resolve live windows and pinned apps immediately after an
            // editor save; no Quickshell restart should be necessary.
            svc.clearCache();
        }
    }
}
