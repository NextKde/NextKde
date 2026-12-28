import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { errorText } from "./DesktopErrors.mjs";
import { catalog as chinese } from "../../../../shared/qml/i18n/ZhCatalog.mjs";
import { catalog as portuguese } from "../../../../shared/qml/i18n/PtBrCatalog.mjs";

const read = path => readFileSync(new URL(path, import.meta.url), "utf8");
const service = read("./DesktopFilesService.qml");
const operations = [...service.matchAll(/_platform\((?:entry\.kind[^?]*\? )?"(file\.[a-z-]+)"(?: : "(file\.[a-z-]+)")?/g)]
    .flatMap(match => [match[1], match[2]]).filter(Boolean);
assert.ok(operations.length >= 9, operations.join());

// Whatever code a service answers with, the text can be translated.
const codes = [
    ...read("../../../../platform/src/daemon/PlatformServerFiles.cpp").matchAll(/QStringLiteral\("([a-z]+(?:-[a-z]+)+)"\)/g),
    ...read("../../../../platform/src/daemon/PlatformServer.cpp").matchAll(/QStringLiteral\("(command-[a-z]+)"\)/g),
    ...read("../../../../services/data-service/desktop_placement.go").matchAll(/dataError\(request, "([a-z-]+)"/g),
].map(match => match[1]).concat("busy", "timeout", "queue-overflow", "disconnected", "something-new");
assert.ok(codes.length > 20, codes.join());
for (const operation of [...operations, "desktop.place", "desktop.refresh"]) {
    assert.notEqual(operation.startsWith("file.")
        && errorText(operation, { code: "command-failed" }), "Operation did not complete", operation);
    for (const code of codes) {
        const text = errorText(operation, { code, message: "文件传输未完成" });
        if (code === "application-launch-failed")
            continue;
        assert.ok(chinese[text], `${operation} ${code}: no Chinese text for "${text}"`);
        assert.ok(portuguese[text], `${operation} ${code}: no Portuguese text for "${text}"`);
    }
}
assert.equal(errorText("file.rename", { code: "target-exists" }), "That name is already in use");
assert.equal(errorText("file.trash", undefined), "Could not move the files to the Trash");
assert.equal(errorText("file.launch", { code: "application-launch-failed", message: "Could not find the program 'foo'" }),
    "Could not find the program 'foo'");
assert.doesNotMatch(service, /error\?\.message/, "the services' own texts must not reach the user");

// The function that showed these errors was once removed while its call stayed.
const window = read("./DeskCenterWindow.qml").replace(/\/\/.*/g, "");
const members = new Set([...window.matchAll(/\b(?:function|signal) (\w+)/g)].map(match => match[1]));
const missing = [...window.matchAll(/(?<![\w.])root\.(\w+)\(/g)].map(match => match[1])
    .filter(name => !members.has(name));
assert.deepEqual(missing, [], "the desktop window calls functions it does not have");
console.log("desktop errors: every answer of the services has a translated text");
