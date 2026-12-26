import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { join, relative, sep } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { runInNewContext } from "node:vm";

const repo = fileURLToPath(new URL("../..", import.meta.url));
const allowedResolver = "shell/desktop/modules/common/SystemIconResolver.qml";
const iconApis = new Set(["hasThemeIcon", "iconPath"]);
const regexPrefixWords = new Set([
    "await", "case", "delete", "do", "else", "in", "instanceof", "new",
    "of", "return", "throw", "typeof", "void", "yield",
]);

function isIdentifierStart(char) {
    return /[A-Za-z_$]/.test(char);
}

function isIdentifierPart(char) {
    return /[A-Za-z0-9_$]/.test(char);
}

// QML mixes declarative syntax with JavaScript expressions. This scanner keeps
// only code tokens so comments, quoted text and regex literals cannot hide or
// invent a direct provider call. Template expressions still go through the
// same token scanner; raw template text does not.
export function findProviderCalls(source) {
    const tokens = [];
    let index = 0;
    let line = 1;

    function advance() {
        if (source[index] === "\n")
            line++;
        index++;
    }

    function push(type, value, atLine = line) {
        tokens.push({ type, value, line: atLine });
    }

    function skipLineComment() {
        while (index < source.length && source[index] !== "\n")
            advance();
    }

    function skipBlockComment() {
        advance();
        advance();
        while (index < source.length) {
            if (source[index] === "*" && source[index + 1] === "/") {
                advance();
                advance();
                return;
            }
            advance();
        }
    }

    function skipQuoted(quote) {
        const startLine = line;
        advance();
        while (index < source.length) {
            if (source[index] === "\\") {
                advance();
                if (index < source.length)
                    advance();
            } else if (source[index] === quote) {
                advance();
                break;
            } else {
                advance();
            }
        }
        push("string", "", startLine);
    }

    function regexAllowed() {
        const previous = tokens.at(-1);
        if (!previous)
            return true;
        if (previous.type === "identifier")
            return regexPrefixWords.has(previous.value);
        if (previous.type === "punct")
            return ![")", "]", "}", "."].includes(previous.value);
        return false;
    }

    function trySkipRegex() {
        let cursor = index + 1;
        let inClass = false;
        let escaped = false;
        while (cursor < source.length) {
            const char = source[cursor];
            if (char === "\n" || char === "\r")
                return false;
            if (escaped) {
                escaped = false;
            } else if (char === "\\") {
                escaped = true;
            } else if (char === "[") {
                inClass = true;
            } else if (char === "]") {
                inClass = false;
            } else if (char === "/" && !inClass) {
                cursor++;
                while (cursor < source.length && isIdentifierPart(source[cursor]))
                    cursor++;
                const startLine = line;
                index = cursor;
                push("regex", "", startLine);
                return true;
            }
            cursor++;
        }
        return false;
    }

    function scanTemplate() {
        const startLine = line;
        advance();
        while (index < source.length) {
            if (source[index] === "\\") {
                advance();
                if (index < source.length)
                    advance();
            } else if (source[index] === "`") {
                advance();
                push("template", "", startLine);
                return;
            } else if (source[index] === "$" && source[index + 1] === "{") {
                advance();
                advance();
                push("punct", "{");
                scanCode(true);
                push("punct", "}");
            } else {
                advance();
            }
        }
        push("template", "", startLine);
    }

    function scanNumber() {
        const startLine = line;
        if (source[index] === "0" && /[xXbBoO]/.test(source[index + 1] || "")) {
            advance();
            advance();
            while (index < source.length && /[0-9A-Fa-f_]/.test(source[index]))
                advance();
        } else {
            while (index < source.length && /[0-9_]/.test(source[index]))
                advance();
            if (source[index] === "." && /[0-9]/.test(source[index + 1] || "")) {
                advance();
                while (index < source.length && /[0-9_]/.test(source[index]))
                    advance();
            }
            if (/[eE]/.test(source[index] || "")) {
                advance();
                if (source[index] === "+" || source[index] === "-")
                    advance();
                while (index < source.length && /[0-9_]/.test(source[index]))
                    advance();
            }
        }
        push("number", "", startLine);
    }

    function scanCode(stopAtClosingBrace) {
        let braceDepth = 0;
        while (index < source.length) {
            const char = source[index];
            const next = source[index + 1];
            if (/\s/.test(char)) {
                advance();
                continue;
            }
            if (char === "/" && next === "/") {
                skipLineComment();
                continue;
            }
            if (char === "/" && next === "*") {
                skipBlockComment();
                continue;
            }
            if (char === "\"" || char === "'") {
                skipQuoted(char);
                continue;
            }
            if (char === "`") {
                scanTemplate();
                continue;
            }
            if (char === "/" && next !== "=" && regexAllowed() && trySkipRegex())
                continue;
            if (isIdentifierStart(char)) {
                const atLine = line;
                let start = index;
                while (index < source.length && isIdentifierPart(source[index]))
                    advance();
                push("identifier", source.slice(start, index), atLine);
                continue;
            }
            if (/[0-9]/.test(char)) {
                scanNumber();
                continue;
            }
            if (char === "{") {
                braceDepth++;
                push("punct", char);
                advance();
                continue;
            }
            if (char === "}") {
                if (stopAtClosingBrace && braceDepth === 0) {
                    advance();
                    return;
                }
                braceDepth = Math.max(0, braceDepth - 1);
                push("punct", char);
                advance();
                continue;
            }
            push("punct", char);
            advance();
        }
    }

    scanCode(false);
    const calls = [];
    for (let cursor = 0; cursor + 2 < tokens.length; cursor++) {
        if (tokens[cursor].type !== "identifier"
                || tokens[cursor].value !== "Quickshell"
                || tokens[cursor + 1].type !== "punct"
                || tokens[cursor + 1].value !== "."
                || tokens[cursor + 2].type !== "identifier"
                || !iconApis.has(tokens[cursor + 2].value))
            continue;
        calls.push({ api: tokens[cursor + 2].value, line: tokens[cursor].line });
    }
    return calls;
}

function qmlFiles(root) {
    const files = [];
    function visit(directory) {
        for (const entry of readdirSync(directory, { withFileTypes: true })) {
            const path = join(directory, entry.name);
            if (entry.isDirectory())
                visit(path);
            else if (entry.isFile() && entry.name.endsWith(".qml"))
                files.push(path);
        }
    }
    visit(root);
    return files;
}

test("scanner finds real provider calls outside comments, strings and regex literals", () => {
    const source = [
        "// Quickshell.hasThemeIcon(\"comment\")",
        "/* Quickshell.iconPath(\"comment\") */",
        "property string label: \"Quickshell.hasThemeIcon inside text\"",
        "property string single: 'Quickshell.iconPath inside text'",
        "property var pattern: /Quickshell\\.iconPath\\(/",
        "property real ratio: 10 / 2",
        "property bool exact: Quickshell.hasThemeIcon(\"exact\")",
        "property string fallback: `raw Quickshell.hasThemeIcon ${Quickshell.iconPath(\"fallback\", true)} tail`",
    ].join("\n");
    assert.deepEqual(findProviderCalls(source), [
        { api: "hasThemeIcon", line: 7 },
        { api: "iconPath", line: 8 },
    ]);
});

test("only SystemIconResolver directly calls Quickshell iconPath", () => {
    const violations = [];
    for (const root of ["shell", "shared", "apps"]) {
        for (const file of qmlFiles(join(repo, root))) {
            const path = relative(repo, file).split(sep).join("/");
            for (const call of findProviderCalls(readFileSync(file, "utf8"))) {
                if (call.api === "hasThemeIcon")
                    violations.push(`${path}:${call.line} Quickshell.hasThemeIcon`);
                else if (path !== allowedResolver)
                    violations.push(`${path}:${call.line} Quickshell.${call.api}`);
            }
        }
    }
    assert.deepEqual(violations, [],
        "QIcon::fromTheme lookup must stay in SystemIconResolver and exact-name probes must disappear");
});

test("SystemIconResolver exposes the provider-equivalent contract", () => {
    const source = readFileSync(join(repo, allowedResolver), "utf8");
    for (const name of [
        "canResolveThemeIcon",
        "themeIconSource",
        "nameFromCandidates",
        "sourceFromCandidates",
        "source",
    ])
        assert.match(source, new RegExp(`function\\s+${name}\\s*\\(`),
            `${name} is part of the shared icon-resolution contract`);
    assert.doesNotMatch(source, /Quickshell\.hasThemeIcon/);
});

test("resolver uses each provider result directly and sees theme changes", () => {
    const source = readFileSync(join(repo, allowedResolver), "utf8");
    // The singleton methods are plain JavaScript. Stub only the provider to
    // count calls without altering the actual QML resolver or caching.
    const methods = /^    function [\s\S]+(?=\n}\s*$)/m.exec(source)?.[0];
    assert.ok(methods, "extract JavaScript methods from SystemIconResolver");
    const calls = [];
    let theme = "theme-a";
    const resolver = runInNewContext(methods + `
        ;({ canResolveThemeIcon, themeIconSource, nameFromCandidates, sourceFromCandidates })
    `, {
        Quickshell: {
            iconPath(name, check) {
                calls.push([name, check]);
                if (name === "broken")
                    throw new Error("provider unavailable for this name");
                if (name === "ready" || name === "image-missing")
                    return `image://icon/${name}?fallback=${theme}`;
                return "";
            },
        },
    });
    assert.equal(resolver.themeIconSource(" ready "), "image://icon/ready?fallback=theme-a");
    assert.deepEqual(calls.splice(0), [["ready", true]]);

    theme = "theme-b";
    assert.equal(resolver.sourceFromCandidates(["broken", " ready ", "later"]),
        "image://icon/ready?fallback=theme-b");
    assert.deepEqual(calls.splice(0), [["broken", true], ["ready", true]]);

    assert.equal(resolver.sourceFromCandidates("unknown"), "image://icon/image-missing?fallback=theme-b");
    assert.deepEqual(calls.splice(0), [["unknown", true], ["image-missing", true]]);
    assert.equal(resolver.nameFromCandidates(["", " ready "], ""), "ready");
    assert.deepEqual(calls.splice(0), [["ready", true]]);
    assert.equal(resolver.sourceFromCandidates(["unknown"], ""), "");
    assert.deepEqual(calls.splice(0), [["unknown", true]]);
    assert.equal(resolver.canResolveThemeIcon(""), false);
    assert.deepEqual(calls, []);
});

test("shared icon resolution call sites use SystemIconResolver", () => {
    const appPresentation = readFileSync(join(
        repo, "shell/desktop/modules/common/AppPresentationService.qml"), "utf8");
    const layeredTheme = readFileSync(join(
        repo, "shell/desktop/modules/common/LayeredIconThemeService.qml"), "utf8");
    assert.match(appPresentation,
        /SystemIconResolver\.themeIconSource\(value\)/);
    assert.match(layeredTheme,
        /SystemIconResolver\.themeIconSource\(mapped\)/);
});

test("WidgetHostService uses the unified theme icon probe", () => {
    const source = readFileSync(join(repo, "shell/desktop/modules/deskcenter/WidgetHostService.qml"), "utf8");
    assert.match(source, /SystemIconResolver\.canResolveThemeIcon\(themeName\)/);
});

test("AppPresentationService expires negative icon cache entries without dropping positive hits", () => {
    const source = readFileSync(join(
        repo, "shell/desktop/modules/common/AppPresentationService.qml"), "utf8");
    const methodBlock = source.slice(
        source.indexOf("function clearNegativeIconCache()"),
        source.indexOf("function genericIconSource()"),
    );
    assert.ok(methodBlock.includes("_negativeIconCache"), "expected negative cache implementation");
    let now = 1000;
    const calls = [];
    const available = new Set(["existing-app"]);
    const timer = {
        running: false,
        stop() { this.running = false; },
        restart() { this.running = true; },
    };
    const service = {
        _iconCache: {},
        _negativeIconCache: {},
        negativeCacheTtlMs: 15000,
        negativeRefreshMaxRetries: 2,
        _negativeRefreshAttempts: 0,
        revision: 0,
    };
    const api = runInNewContext(methodBlock + `
        ;({ clearNegativeIconCache, _probeNegativeCache, iconSource })
    `, {
        Date: { now: () => now },
        service,
        _negativeRefreshTimer: timer,
        BundledIcons: { appIconSource: () => "" },
        SystemIconResolver: {
            themeIconSource(name) {
                calls.push(name);
                return available.has(name) ? `image://icon/${name}` : "";
            },
        },
        get _iconCache() { return service._iconCache; },
        set _iconCache(v) { service._iconCache = v; },
        get _negativeIconCache() { return service._negativeIconCache; },
        set _negativeIconCache(v) { service._negativeIconCache = v; },
        get _negativeRefreshAttempts() { return service._negativeRefreshAttempts; },
        set _negativeRefreshAttempts(v) { service._negativeRefreshAttempts = v; },
        get negativeCacheTtlMs() { return service.negativeCacheTtlMs; },
        get negativeRefreshMaxRetries() { return service.negativeRefreshMaxRetries; },
    });

    assert.equal(api.iconSource("existing-app"), "image://icon/existing-app");
    assert.equal(api.iconSource("existing-app"), "image://icon/existing-app");
    assert.deepEqual(calls.splice(0), ["existing-app"]);

    assert.equal(api.iconSource("late-icon-app"), "");
    assert.equal(api.iconSource("late-icon-app"), "");
    assert.deepEqual(calls.splice(0), ["late-icon-app"]);
    assert.equal(timer.running, true);

    assert.equal(api.clearNegativeIconCache(), true);
    assert.equal(timer.running, false);
    assert.equal(api.iconSource("existing-app"), "image://icon/existing-app");
    assert.deepEqual(calls, []);

    assert.equal(api.iconSource("late-icon-app"), "");
    calls.splice(0);
    available.add("late-icon-app");
    now += 15000;
    timer.running = false;
    api._probeNegativeCache();
    assert.equal(service._iconCache["late-icon-app"], "image://icon/late-icon-app");
    assert.equal(service.revision, 1);
    assert.deepEqual(calls.splice(0), ["late-icon-app"]);

    assert.equal(api.iconSource("never-exists"), "");
    calls.splice(0);
    now += 15000;
    timer.running = false;
    api._probeNegativeCache();
    now += 15000;
    timer.running = false;
    api._probeNegativeCache();
    assert.equal(service.revision, 1);
    assert.equal(service._negativeRefreshAttempts, 2);
    assert.equal(timer.running, false);
});
