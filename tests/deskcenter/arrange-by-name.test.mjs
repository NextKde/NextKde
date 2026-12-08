import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import {
    compareVisibleNames,
    visibleDesktopName
} from "../../shell/desktop/modules/deskcenter/DesktopOrder.mjs";

// Arrange by Name used to compare the on-disk file name. Launcher ids such as
// com.brave.Browser.desktop then sorted under C, while the icon label is Brave.
const launchers = [
    ["cachyos-pi.desktop", "CachyOS Package Installer"],
    ["chromium.desktop", "Chromium"],
    ["com.brave.Browser.desktop", "Brave"],
    ["com.dongpl.linglong-store.v2.desktop", "Linyaps Store Community Edition"],
    ["com.obsproject.Studio.desktop", "OBS Studio"],
    ["dev.zed.Zed.desktop", "Zed"],
    ["GitKraken.desktop", "GitKraken"],
    ["jetbrains-idea.desktop", "IntelliJ IDEA Ultimate Edition"],
    ["MATLABWindow.desktop", "MATLAB R2026b"],
    ["md.obsidian.Obsidian.desktop", "Obsidian"],
    ["net.lutris.Lutris.desktop", "Lutris"],
    ["org.mozilla.firefox.desktop", "Firefox"],
    ["proton-mail.desktop", "Proton Mail"],
    ["proton-pass.desktop", "Proton Pass"],
    ["pycharm.desktop", "PyCharm"],
    ["spark-store.desktop", "Spark Store"],
    ["steam.desktop", "Steam"],
    ["sublime_merge.desktop", "Sublime Merge"],
    ["sublime_text.desktop", "Sublime Text"],
    ["tabby.desktop", "Tabby"],
    ["typora.desktop", "Typora"],
    ["vscodium.desktop", "VSCodium"],
    ["winboat.desktop", "WinBoat"]
].map(function([name, title]) {
    return { name: name, title: title, kind: "launcher" };
});

const byLabel = launchers.slice().sort(function(left, right) {
    return compareVisibleNames(left, right, true);
});
assert.deepEqual(byLabel.map(function(entry) { return entry.title; }), [
    "Brave",
    "CachyOS Package Installer",
    "Chromium",
    "Firefox",
    "GitKraken",
    "IntelliJ IDEA Ultimate Edition",
    "Linyaps Store Community Edition",
    "Lutris",
    "MATLAB R2026b",
    "OBS Studio",
    "Obsidian",
    "Proton Mail",
    "Proton Pass",
    "PyCharm",
    "Spark Store",
    "Steam",
    "Sublime Merge",
    "Sublime Text",
    "Tabby",
    "Typora",
    "VSCodium",
    "WinBoat",
    "Zed"
]);

const byFileName = launchers.slice().sort(function(left, right) {
    return left.name.localeCompare(right.name);
});
assert.notDeepEqual(
    byFileName.map(function(entry) { return entry.title; }),
    byLabel.map(function(entry) { return entry.title; }),
    "file-name order must not be treated as label order");
assert.ok(byFileName.findIndex(function(entry) { return entry.title === "Brave"; })
    > byFileName.findIndex(function(entry) { return entry.title === "Chromium"; }));

assert.equal(visibleDesktopName(
    { name: "notes.txt", kind: "text" }, false), "notes");
assert.equal(visibleDesktopName(
    { name: "notes.txt", kind: "text" }, true), "notes.txt");
assert.equal(visibleDesktopName(
    { name: "Project.old", kind: "folder" }, false), "Project.old");
assert.equal(visibleDesktopName(
    { name: "com.brave.Browser.desktop", title: "Brave", kind: "launcher" }, true),
    "Brave");
assert.equal(visibleDesktopName(
    { name: "battle-net.desktop", title: "Battle.net", kind: "launcher" }, false),
    "Battle.net");
assert.equal(visibleDesktopName(
    { name: "untitled.desktop", kind: "launcher" }, false), "untitled");
assert.equal(compareVisibleNames(
    { name: "readme.md", kind: "text" },
    { name: "readme.txt", kind: "text" }, false), 0);

const deskcenter = readFileSync(
    new URL("../../shell/desktop/modules/deskcenter/DeskCenterWindow.qml", import.meta.url),
    "utf8");
const arrangeStart = deskcenter.indexOf("function arrange(compare)");
const arrangeEnd = deskcenter.indexOf("function arrangeByType()");
assert.ok(arrangeStart >= 0 && arrangeEnd > arrangeStart);

// Execute the JavaScript from the QML entry point and capture the order it
// hands to persistence and the grid.
const screenEntries = [
    { name: "notes.txt", kind: "text" },
    { name: "z-folder", kind: "folder" },
    { name: "notes.old.txt", kind: "text" },
    { name: "notes.md", kind: "text" }
];
const arrangeFunctions = deskcenter.slice(arrangeStart, arrangeEnd);
function assertArrangedNames(showExtensions, expectedNames) {
    let savedNames;
    let gridNames;
    const namesOf = entries => Array.from(entries, entry => entry.name);
    runInNewContext(arrangeFunctions + "\narrangeByName()", {
        DesktopOrder: { compareVisibleNames },
        desktopLayout: { showExtensions },
        screenEntries,
        saveOrder(entries) {
            savedNames = namesOf(entries);
        },
        freeSlotDesktop: {
            resetLayout(entries) {
                gridNames = namesOf(entries);
            }
        }
    });
    assert.deepEqual(savedNames, expectedNames);
    assert.deepEqual(gridNames, expectedNames);
}

assertArrangedNames(true, ["z-folder", "notes.md", "notes.old.txt", "notes.txt"]);
assertArrangedNames(false, ["z-folder", "notes.md", "notes.txt", "notes.old.txt"]);

console.log("Desktop arrange by name: order follows the icon label");
