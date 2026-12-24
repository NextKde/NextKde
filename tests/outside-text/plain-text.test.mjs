import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

// Window titles, network names, song titles and the like come from web pages,
// radios and files. Text guesses the format unless told otherwise, so a title
// with an <img> tag made the shell fetch the picture and hid the real title.
const root = fileURLToPath(new URL("../..", import.meta.url));
const outside = new RegExp("\\b(?:" + [
    "title", "\\w*Title", "ssid", "artist", "\\w*Artist", "album", "lyric", "\\w*Lyric",
    "displayName", "appName", "toolbarLabel", "tooltip", "bubbleText",
    "primaryText", "secondaryText", "message", "modelData\\??\\.name", "entry\\??\\.name",
    "modelData\\.label \\|\\|", // global menu entries
].join("|") + ")(?!\\w)");

function* qmlFiles(directory) {
    for (const entry of readdirSync(join(root, directory), { withFileTypes: true })) {
        const path = join(directory, entry.name);
        if (entry.isDirectory())
            yield* qmlFiles(path);
        else if (entry.name.endsWith(".qml"))
            yield path;
    }
}

// The bindings of every plain Text element, without those of its children.
function* textElements(source) {
    for (const start of source.matchAll(/(?<![\w.])Text \{/g)) {
        let depth = 1;
        let own = "";
        for (let at = start.index + start[0].length; depth > 0 && at < source.length; at++) {
            const skipped = /^(?:"(?:\\.|[^"\\])*"|\/\/[^\n]*)/.exec(source.slice(at, at + 2000));
            if (skipped) {
                at += skipped[0].length - 1;
                continue;
            }
            const char = source[at];
            depth += char === "{" ? 1 : char === "}" ? -1 : 0;
            if (depth === 1)
                own += char;
        }
        const text = /(?:^|[;\n])\s*text:([\s\S]*?)(?=[;\n]\s*[\w.]+\s*[:{]|$)/.exec(own);
        yield { line: source.slice(0, start.index).split("\n").length,
            text: text?.[1] ?? "", plain: /\btextFormat: Text\.PlainText\b/.test(own) };
    }
}

test("the shared shell text shows markup as it is", () => {
    const common = "shell/desktop/modules/common/";
    assert.match(readFileSync(join(root, common, "ShellText.qml"), "utf8"),
        /^ {4}textFormat: Text\.PlainText$/m);
    assert.match(readFileSync(join(root, common, "GlassText.qml"), "utf8"), /^ShellText \{$/m);
});

test("names from outside are plain text everywhere", () => {
    let checked = 0;
    const open = [];
    for (const directory of ["shell/desktop", "widgets"])
        for (const path of qmlFiles(directory))
            for (const element of textElements(readFileSync(join(root, path), "utf8"))) {
                if (!outside.test(element.text))
                    continue;
                checked++;
                if (!element.plain)
                    open.push(`${path}:${element.line} ${element.text.trim().split("\n")[0]}`);
            }
    assert.deepEqual(open, [], "add textFormat: Text.PlainText");
    assert.ok(checked > 30, `only ${checked} texts found`);
});
