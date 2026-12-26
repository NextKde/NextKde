// test_launcher_search.mjs — unit tests for LauncherSearch.mjs
import assert from "node:assert/strict";
import { search } from "./LauncherSearch.mjs";

const apps = [
    { id: "org.kde.kate", name: "Kate", genericName: "Advanced Text Editor", keywords: "text;editor;programming" },
    { id: "firefox", name: "Firefox", genericName: "Web Browser", keywords: "Internet;WWW;Browser;Web" },
    { id: "org.gnome.Epiphany", name: "Web", genericName: "", keywords: "browser;internet" },
    { id: "code", name: "Visual Studio Code", genericName: "Text Editor", keywords: "vscode" },
    { id: "org.kde.kcalc", name: "计算器", genericName: "科学计算器", keywords: "数学；加减乘除；jisuanqi" },
    { id: "org.qutebrowser.qutebrowser", name: "qutebrowser", genericName: "网页浏览器", keywords: "" },
    { id: "org.example.Bare", name: "Bare" },
];
const found = query => search(apps, query).map(app => app.name);

// By name and id, as before.
assert.deepEqual(found("firefox"), ["Firefox"]);
assert.deepEqual(found("code"), ["Visual Studio Code"]);
assert.deepEqual(found("studio"), ["Visual Studio Code"]);
assert.deepEqual(found("kcalc"), ["计算器"]);
assert.deepEqual(found("bar"), ["Bare"]);
assert.deepEqual(found(" FireFox "), ["Firefox"]);

// Enter launches the first result. A word prefix still outranks a substring.
const compound = { id: "plain", name: "文本编辑器" };
const word = { id: "kate", name: "Kate 编辑器" };
assert.deepEqual(search([compound, word], "编辑器"), [word, compound]);
const phrase = { id: "visual", name: "Visual Studio-Code" };
const idPrefix = { id: "studio-code-tool", name: "Other" };
assert.deepEqual(search([phrase, idPrefix], "studio-code"), [idPrefix, phrase]);

// By what the app is, behind every app that is called that.
assert.deepEqual(found("web"), ["Web", "Firefox"]);
assert.deepEqual(found("browser"), ["qutebrowser", "Firefox", "Web"]);
assert.deepEqual(found("text editor"), ["Kate", "Visual Studio Code"]);
assert.deepEqual(found("internet"), ["Firefox", "Web"]);

// Equal matches keep the user's order.
assert.deepEqual(found("editor"), ["Kate", "Visual Studio Code"]);

// Chinese has no spaces, and full-width semicolons separate keywords too.
assert.deepEqual(found("浏览器"), ["qutebrowser"]);
assert.deepEqual(found("减"), ["计算器"]);
assert.deepEqual(found("jisuan"), ["计算器"]);

// One letter searches names and ids only, or it would find nearly everything.
assert.deepEqual(found("j"), []);
assert.deepEqual(found("nothing here"), []);

const player = { id: "player", name: "Player", genericName: "Lecteur vidéo", keywords: "Écran;動画プレイヤー" };
const editor = { id: "editor", name: "Éditeur" };
assert.deepEqual(search([player, editor], "É"), [editor]);
assert.deepEqual(search([player], "dé"), []);
assert.deepEqual(search([player], "vidé"), [player]);
assert.deepEqual(search([player], "éc"), [player]);
assert.deepEqual(search([player], "レイ"), [player]);
